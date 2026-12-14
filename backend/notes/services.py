import base64
import json
import logging
import re
from datetime import date, datetime, timedelta, timezone as dt_timezone
from typing import Optional
import urllib.error
import urllib.parse
import urllib.request

from django.db import transaction
from django.db.models import Count, Max, Q, Sum
from django.utils import timezone

logger = logging.getLogger(__name__)

# Activity-week ranges the API will honor (in days). Anything else is
# clamped to the default week so the frontend range selector can only ask
# for windows the heatmap/calendar were designed to render.
CALENDAR_RANGE_DAYS = {3, 7, 30}
DEFAULT_CALENDAR_RANGE_DAYS = 7

from courses.course_repo import valid_branch, valid_course_repo
from courses.models import Course, CourseOperationLog, CourseOperationTypeChoices
from creators.models import GithubIntegration
from .calendar_fetch import fetch_calendar_text
from planner.models import (
    CalendarFeed,
    HeatmapActivity,
    HeatmapActivityTypeChoices,
    PlannerEvent,
)

from .models import (
    Note,
    NoteActivitySession,
    NoteBlock,
    NoteBlockTypeChoices,
    NoteVersion,
    NoteIndex,
)


def unique_note_name(course, base: str, *, exclude_pk=None) -> str:
    """A URL-safe, course-unique slug from ``base`` (deduped with -2, -3…)."""
    from django.utils.text import slugify

    base_slug = (slugify(base) or "note")[:150]
    existing_qs = Note.objects.filter(course_id=course).exclude(name="")
    if exclude_pk is not None:
        existing_qs = existing_qs.exclude(pk=exclude_pk)
    existing = set(existing_qs.values_list("name", flat=True))
    candidate = base_slug
    counter = 2
    while candidate in existing:
        suffix = f"-{counter}"
        candidate = f"{base_slug[:150 - len(suffix)]}{suffix}"
        counter += 1
    return candidate


def assign_note_course(note: Note, course) -> None:
    """Repository paths belong to a course, even when another repo uses the same filenames."""
    if note.course_id_id != getattr(course, "pk", None):
        note.git_path = None
        if course and note.name:
            note.name = unique_note_name(course, note.name, exclude_pk=note.pk)
    note.course_id = course


def ensure_note_name(note: Note) -> str:
    """Assign a unique-per-course ``name`` if the note lacks one. Imported
    notes derive it from their ``git_path`` (an ``index``/``README`` takes
    its folder name for friendlier links); others from the title. Notes
    with no course are left unnamed. Does not save — the caller persists."""
    import posixpath

    if note.name:
        return note.name
    if note.course_id is None:
        return ""
    base = ""
    if note.git_path:
        stem = posixpath.splitext(posixpath.basename(note.git_path))[0]
        if stem.lower() in ("index", "readme"):
            parent = posixpath.basename(posixpath.dirname(note.git_path))
            stem = parent or stem
        base = stem
    base = base or note.title or "note"
    note.name = unique_note_name(note.course_id, base, exclude_pk=note.pk)
    return note.name


def build_heatmap_payload(creator, center_date=None, days_before=182, days_after=182):
    today = center_date or timezone.localdate()
    start_date = today - timedelta(days=days_before)
    end_date = today + timedelta(days=days_after)

    past_rows = (
        HeatmapActivity.objects.filter(
            creator_id=creator,
            activity_date__gte=start_date,
            activity_date__lte=today,
            activity_type=HeatmapActivityTypeChoices.CREATED,
        )
        .values("activity_date")
        .annotate(created_notes=Count("id"), peak_words=Max("word_count"))
    )
    future_rows = (
        PlannerEvent.objects.filter(
            creator_id=creator,
            event_date__gte=today,
            event_date__lte=end_date,
        )
        .values("event_date")
        .annotate(total_weight=Sum("difficulty_weight"))
    )

    past_map = {}
    for row in past_rows:
        created_notes = int(row["created_notes"] or 0)
        peak_words = int(row["peak_words"] or 0)
        word_grade = min(4, max(0, peak_words // 100))
        if peak_words > 0 and word_grade == 0:
            word_grade = 1
        past_map[row["activity_date"]] = min(4, max(created_notes, word_grade))
    future_map = {row["event_date"]: int(row["total_weight"] or 0) for row in future_rows}

    cells = []
    current = start_date
    while current <= end_date:
        past_value = past_map.get(current, 0)
        future_value = future_map.get(current, 0)
        if current < today:
            cell_kind = "past"
        elif current > today:
            cell_kind = "future"
        else:
            cell_kind = "today"
        cells.append(
            {
                "date": current.isoformat(),
                "kind": cell_kind,
                "past_value": past_value,
                "future_value": future_value,
                "intensity": past_value if current <= today else min(4, future_value),
                "is_today": current == today,
            }
        )
        current += timedelta(days=1)

    return {
        "today": today.isoformat(),
        "start_date": start_date.isoformat(),
        "end_date": end_date.isoformat(),
        "days_before": days_before,
        "days_after": days_after,
        "cells": cells,
        "max_past_value": max(past_map.values(), default=0),
        "max_future_value": max(future_map.values(), default=0),
    }


def planner_event_payload(event: PlannerEvent):
    starts_at = event.starts_at or timezone.make_aware(datetime.combine(event.event_date, datetime.min.time().replace(hour=12)))
    ends_at = event.ends_at or (starts_at + timedelta(hours=1))
    return {
        "id": event.id,
        "title": event.title,
        "event_date": event.event_date.isoformat(),
        "starts_at": starts_at.isoformat(),
        "ends_at": ends_at.isoformat(),
        "difficulty_weight": event.difficulty_weight,
        "description": event.description or "",
        "course_id": event.course_id_id,
        "course": (
            {
                "id": event.course_id.id,
                "title": event.course_id.title,
                "slug": event.course_id.slug,
                "color_hue": event.course_id.color_hue,
            }
            if event.course_id_id
            else None
        ),
        "is_completed": event.is_completed,
        "completed_at": event.completed_at.isoformat() if event.completed_at else None,
        "recurrence_freq": event.recurrence_freq,
        "recurrence_interval": event.recurrence_interval,
        "recurrence_end_date": event.recurrence_end_date.isoformat()
        if event.recurrence_end_date
        else None,
        "recurrence_count": event.recurrence_count,
    }


def _add_months(base_date, months):
    """Add `months` calendar months to a date, clamping the day to the
    last valid day of the target month (e.g. Jan 31 + 1 month -> Feb 28/29)."""
    month_index = base_date.month - 1 + months
    year = base_date.year + month_index // 12
    month = month_index % 12 + 1
    # Days in target month (handles leap years via a probe on the 28th).
    if month == 12:
        next_month_first = date(year + 1, 1, 1)
    else:
        next_month_first = date(year, month + 1, 1)
    last_day = (next_month_first - timedelta(days=1)).day
    return date(year, month, min(base_date.day, last_day))


def _add_period(base_date, freq, interval, step):
    """Return the date `step` recurrences after `base_date`.

    freq: 'W' weekly, 'M' monthly, 'Y' yearly. `interval` is the multiplier
    (every N weeks/months/years)."""
    if freq == "W":
        return base_date + timedelta(weeks=interval * step)
    if freq == "M":
        return _add_months(base_date, interval * step)
    if freq == "Y":
        return _add_months(base_date, 12 * interval * step)
    return base_date


# Hard ceiling so a malformed rule (interval=0 already normalised to 1) can
# never spin the expansion loop forever; a daily-ish cap over a decade.
_MAX_OCCURRENCES = 4000


def _expand_occurrence_dates(event, window_start, window_end):
    """Yield the occurrence dates of `event` that fall within
    [window_start, window_end], honouring recurrence_end_date (inclusive)
    and recurrence_count (total occurrences including the first)."""
    freq = event.recurrence_freq or "N"
    base = event.event_date
    if freq == "N":
        if window_start <= base <= window_end:
            yield base
        return
    interval = event.recurrence_interval or 1
    if interval < 1:
        interval = 1
    end_date = event.recurrence_end_date
    max_count = event.recurrence_count
    step = 0
    while step < _MAX_OCCURRENCES:
        if max_count is not None and step >= max_count:
            return
        occ = _add_period(base, freq, interval, step)
        if end_date is not None and occ > end_date:
            return
        if occ > window_end:
            return
        if occ >= window_start:
            yield occ
        step += 1


def _occurrence_payload(event, occ_date):
    """planner_event_payload for a single expanded occurrence: shift the
    start/end datetimes by the day delta from the base occurrence so the
    time-of-day is preserved, and tag the concrete occurrence date."""
    payload = planner_event_payload(event)
    delta_days = (occ_date - event.event_date).days
    if delta_days:
        starts_at = datetime.fromisoformat(payload["starts_at"]) + timedelta(days=delta_days)
        ends_at = datetime.fromisoformat(payload["ends_at"]) + timedelta(days=delta_days)
        payload["starts_at"] = starts_at.isoformat()
        payload["ends_at"] = ends_at.isoformat()
    payload["event_date"] = occ_date.isoformat()
    payload["occurrence_date"] = occ_date.isoformat()
    return payload


def planner_deadline_payload(event: PlannerEvent, now=None, occ_date=None):
    """Urgency payload for a deadline. When `occ_date` is given (a recurring
    series' concrete upcoming occurrence), urgency is measured against that
    shifted start rather than the stored base occurrence."""
    reference = now or timezone.now()
    payload = _occurrence_payload(event, occ_date) if occ_date else planner_event_payload(event)
    starts_at = datetime.fromisoformat(payload["starts_at"])
    if timezone.is_naive(starts_at):
        starts_at = timezone.make_aware(starts_at)
    hours_remaining = max((starts_at - reference).total_seconds() / 3600.0, 1 / 60.0)
    urgency = round(float(event.difficulty_weight) / hours_remaining, 4)
    payload["urgency_score"] = urgency
    return payload


def note_preview_lines(note: Note, limit: int = 3):
    lines = [line.strip() for line in (note.content or "").splitlines() if line.strip()]
    if lines and lines[0].startswith("# "):
        lines = lines[1:]
    return lines[:limit]


def note_markdown(note: Note) -> str:
    title = note.title or "Untitled"
    body = note.content or ""
    if body.startswith("# "):
        return body
    return f"# {title}\n\n{body}".strip()


def snapshot_note_version(note: Note, reason: str = "manual") -> NoteVersion:
    version = NoteVersion.objects.create(
        note_id=note,
        creator_id=note.creator_id,
        title=note.title,
        description=note.description or "",
        content=note.content or "",
        metadata_json=note.metadata_json or "",
        editor_mode=note.editor_mode,
        reason=reason,
    )
    prune_recent_versions(note)
    return version


def prune_recent_versions(note: Note) -> None:
    versions = list(note.versions.order_by("-date_created"))
    if len(versions) <= 12:
        return
    for version in versions[12:]:
        version.delete()


def restore_note_version(note: Note, version: NoteVersion) -> None:
    note.title = version.title
    note.description = version.description
    note.content = version.content
    note.metadata_json = version.metadata_json
    note.editor_mode = version.editor_mode
    note.save()


def version_label(version: NoteVersion) -> str:
    reason = (version.reason or "").lower()
    if reason == "autosave_1m":
        return "AutoSave-1m"
    if reason == "autosave_10m":
        return "AutoSave-10m"
    if reason == "autosave_1h":
        return "AutoSave-1h"
    return timezone.localtime(version.date_created).strftime("%Y-%m-%d %H:%M")


def note_session_payload(session: NoteActivitySession):
    ends_at = session.ended_at or (session.started_at + timedelta(minutes=15))
    return {
        "id": session.id,
        "title": session.title,
        "kind": "note_session",
        "note_id": session.note_id_id,
        "course_id": session.note_id.course_id_id,
        "summary": session.summary,
        "starts_at": session.started_at.isoformat(),
        "ends_at": ends_at.isoformat(),
    }


def parse_ical_datetime(raw_value: str):
    value = raw_value.strip()
    if not value:
        return None
    if "T" not in value:
        return datetime.strptime(value, "%Y%m%d").replace(tzinfo=dt_timezone.utc)
    is_utc = value.endswith("Z")
    normalized = value.rstrip("Z")
    for fmt in ("%Y%m%dT%H%M%S", "%Y%m%dT%H%M"):
        try:
            dt = datetime.strptime(normalized, fmt)
            tzinfo = dt_timezone.utc if is_utc else timezone.get_current_timezone()
            return dt.replace(tzinfo=tzinfo)
        except ValueError:
            continue
    raise ValueError(f"Unsupported iCal datetime format: {raw_value}")


def normalize_calendar_url(url: str) -> str:
    """Convert common Google Calendar share URLs into their ``.ics`` form.

    Users frequently paste the HTML share link from Google Calendar (the one
    behind the "public URL" or "share" button) instead of the
    ``Secret address in iCal format``. The HTML URLs can't be parsed as iCal,
    so we rewrite them to the canonical
    ``https://calendar.google.com/calendar/ical/<id>/public/basic.ics`` form
    when we can confidently recover the calendar id.

    Supported input shapes:

    - ``https://calendar.google.com/calendar/ical/.../basic.ics`` (returned as-is)
    - ``https://calendar.google.com/calendar/embed?src=<id>&...``
    - ``https://calendar.google.com/calendar/u/0/r?cid=<base64>``
    - ``https://calendar.google.com/calendar?cid=<base64>``

    For any other URL (iCloud, Outlook, raw ``.ics`` files), the original URL
    is returned unchanged so existing subscriptions keep working.
    """

    if not url:
        return url
    try:
        parsed = urllib.parse.urlsplit(url)
    except ValueError:
        return url
    host = (parsed.netloc or "").lower()
    if "calendar.google.com" not in host:
        return url
    # Already an iCal endpoint — no rewrite needed.
    if "/calendar/ical/" in parsed.path:
        return url
    query = urllib.parse.parse_qs(parsed.query)
    cal_id = None
    src_values = query.get("src") or []
    if src_values:
        cal_id = src_values[0]
    if cal_id is None:
        cid_values = query.get("cid") or []
        if cid_values:
            raw_cid = cid_values[0]
            # Google's cid= parameter is base64-url encoded, occasionally
            # without padding. Re-pad before decoding.
            padding = "=" * (-len(raw_cid) % 4)
            try:
                decoded = base64.urlsafe_b64decode(raw_cid + padding)
                cal_id = decoded.decode("utf-8", errors="ignore").strip()
            except Exception:
                cal_id = None
    if not cal_id:
        return url
    quoted = urllib.parse.quote(cal_id, safe="")
    return f"https://calendar.google.com/calendar/ical/{quoted}/public/basic.ics"


WELCOME_NOTE_TITLE = "Welcome to Notechondria"

WELCOME_NOTE_BODY = (
    "Start a note, collect an idea or discover a public course.\n\n"
    "- **Editor** — write a note and save with Ctrl/Cmd + S. You can "
    "give it a course now or leave it in your inbox.\n"
    "- **Library** — explore notes by course, module and #topic. "
    "Bookmark a useful page to keep it close.\n"
    "- **Portal** — read notes and short posts. New writing stays "
    "private until you choose to share it.\n\n"
    "History is kept on this device. Pause or clear it in the History tab."
)


def seed_welcome_note(creator) -> Optional[Note]:
    """Ensure *creator* has a single welcome note in the uncategorized
    bucket (i.e., a Note with ``course_id=None``).

    0.1.120 collapsed the special Inbox course into the natural "category
    not selected" state. This seeder no longer creates any Course row; it
    only writes a welcome ``Note`` directly into the uncategorized bucket.

    Idempotent — if any non-deleted note already exists for this creator
    (anywhere, in any category), the user has already been through
    onboarding and we skip. Used by the OAuth/Casdoor account-creation
    flow so a brand-new account paints something on first load.

    Returns the welcome ``Note`` if one was created, or ``None`` if
    nothing had to be done.
    """

    # Late import avoids a circular dependency with ``notes.api`` (which
    # in turn imports from ``services``).
    from notechondria.utils import generate_unique_id

    if Note.objects.filter(creator_id=creator, deleted_at__isnull=True).exists():
        return None

    note = Note.objects.create(
        creator_id=creator,
        course_id=None,
        sharing_id=generate_unique_id(Note, "sharing_id"),
        title=WELCOME_NOTE_TITLE,
        description="A quick tour of Notechondria's editor, planner and portal.",
        editor_mode="G",
        content=WELCOME_NOTE_BODY,
    )
    # Persist the welcome markdown as block content so the editor renders the
    # same text regardless of which editor mode the user opens it with.
    title_block = NoteBlock.objects.create(
        creator_id=creator,
        note_id=note,
        block_type=NoteBlockTypeChoices.TITLE,
        text=WELCOME_NOTE_TITLE,
        is_AI_generated=False,
    )
    NoteIndex.objects.create(note_id=note, index=0, noteblock_id=title_block)
    body_block = NoteBlock.objects.create(
        creator_id=creator,
        note_id=note,
        block_type=NoteBlockTypeChoices.TEXT,
        text=WELCOME_NOTE_BODY,
        is_AI_generated=False,
    )
    NoteIndex.objects.create(note_id=note, index=1, noteblock_id=body_block)
    return note


# Backwards-compat alias kept so callers that still import the
# pre-0.1.120 name resolve to the new uncategorized-bucket seeder. Will
# be removed once every downstream call site has been updated.
seed_inbox_and_welcome_note = seed_welcome_note


def read_calendar_feed(feed: CalendarFeed) -> str:
    if feed.raw_ical:
        return feed.raw_ical
    if feed.source_url:
        target = normalize_calendar_url(feed.source_url)
        # Refuses private, loopback, and metadata hosts, also after a
        # redirect (issue #42, BlockedCalendarURL is a ValueError).
        body = fetch_calendar_text(
            target,
            {
                # Some providers (notably Google Calendar) reject requests
                # without a real User-Agent header.
                "User-Agent": "Notechondria/0.1 (+calendar-feed)",
                "Accept": "text/calendar, */*;q=0.1",
            },
        )
        # Google serves an HTML sign-in/consent page (HTTP 200) instead of
        # an iCal document when the calendar is private or the secret
        # address is wrong. Treat that as a feed error so the caller can log
        # an actionable cause rather than silently rendering zero events.
        if "BEGIN:VCALENDAR" not in body:
            raise ValueError(
                "remote feed did not return iCal data (calendar is likely "
                "private; use the 'Secret address in iCal format' instead of "
                "the public share link)"
            )
        return body
    return ""


def parse_ical_events(raw_ical: str):
    events = []
    current = None
    for raw_line in raw_ical.splitlines():
        line = raw_line.strip()
        if line == "BEGIN:VEVENT":
            current = {}
        elif line == "END:VEVENT":
            if current:
                events.append(current)
            current = None
        elif current is not None and ":" in line:
            key, value = line.split(":", 1)
            current[key.split(";")[0]] = value
    return events


def summarize_calendar_feed(feed, limit=25):
    """Parse a just-saved feed and return a compact import summary so the
    client can show success/failure feedback right after import.

    Returns ``{"ok", "count", "events": [{"title", "starts_at"}...],
    "error"}``. ``ok`` is False (with a human-readable ``error``) when the
    feed could not be fetched or contained no readable iCal data."""
    try:
        raw = read_calendar_feed(feed)
    except urllib.error.HTTPError as exc:
        return {"ok": False, "count": 0, "events": [], "error": f"HTTP {exc.code} fetching the calendar URL."}
    except (urllib.error.URLError, ValueError) as exc:
        return {"ok": False, "count": 0, "events": [], "error": str(exc)}
    except Exception as exc:  # noqa: BLE001 - never let a bad feed 500 the import
        return {"ok": False, "count": 0, "events": [], "error": str(exc)}
    parsed = parse_ical_events(raw)
    events = []
    for item in parsed:
        starts_at = parse_ical_datetime(item.get("DTSTART", ""))
        events.append({
            "title": item.get("SUMMARY", feed.title),
            "starts_at": starts_at.isoformat() if starts_at else None,
        })
    events.sort(key=lambda entry: entry["starts_at"] or "")
    if not events:
        return {
            "ok": False,
            "count": 0,
            "events": [],
            "error": "No calendar events were found in the imported data.",
        }
    return {"ok": True, "count": len(events), "events": events[:limit], "error": None}


# ---------------------------------------------------------------------------
# Course ↔ GitHub binding (shared by the REST view and the MCP tools).
# ---------------------------------------------------------------------------

# Distinguishes "caller did not pass this field" from "caller passed None".
_UNSET = object()


class CourseGitError(ValueError):
    """Raised for an invalid git-binding request (e.g. a malformed repo
    name). Callers map this to a 400 / tool error."""


def course_git_payload(course):
    """Owner-facing git-binding state for a course. ``is_bound`` is the
    simple 'has a repo' flag the repo-selector UI keys off."""
    return {
        "provider": course.git_provider,
        "repo": course.git_repo or "",
        "branch": course.git_branch or "main",
        "sync_enabled": course.git_sync_enabled,
        "sync_timeout_minutes": course.git_sync_timeout_minutes,
        "is_bound": bool(course.git_repo),
        "pending_since": course.git_pending_since.isoformat()
        if course.git_pending_since
        else None,
        "last_synced_at": course.git_last_synced_at.isoformat()
        if course.git_last_synced_at
        else None,
        "last_sync_error": course.git_last_sync_error or "",
    }


def _log_course_git(creator, course, operation_type, metadata):
    CourseOperationLog.objects.create(
        creator_id=creator,
        course_id=course,
        operation_type=operation_type,
        metadata_json=json.dumps(metadata, sort_keys=True) if metadata else "",
    )


@transaction.atomic
def apply_course_git_binding(
    creator,
    course,
    *,
    repo=_UNSET,
    branch=_UNSET,
    sync_enabled=_UNSET,
    sync_timeout_minutes=_UNSET,
):
    """Bind or tune a course repo. Writes are opt-in per destination."""
    # Serialize simultaneous bindings to different courses of the same owner.
    type(creator).objects.select_for_update().get(pk=creator.pk)
    course = Course.objects.select_for_update().filter(pk=course.pk, creator_id=creator).first()
    if course is None:
        raise CourseGitError(
            "Cannot link repository: Backend.Courses.Git/bind — course ownership changed."
        )
    previous = ((course.git_repo or "").lower(), course.git_branch or "main")
    was_bound = bool(course.git_repo)
    if repo is not _UNSET:
        cleaned = (repo or "").strip()
        if cleaned and not valid_course_repo(cleaned):
            raise CourseGitError(
                "Cannot link repository: Backend.Courses.Git/bind — expected 'owner/name'."
            )
        if cleaned:
            if GithubIntegration.objects.filter(creator=creator, repo_full_name__iexact=cleaned).exists():
                raise CourseGitError(
                    "Cannot link repository: Backend.Courses.Git/bind — "
                    "choose a separate repository for the account backup."
                )
            if Course.objects.filter(
                creator_id=creator, git_repo__iexact=cleaned,
            ).exclude(pk=course.pk).exists():
                raise CourseGitError(
                    "Cannot link repository: Backend.Courses.Git/bind — "
                    "the repository is already linked to another course."
                )
        course.git_repo = cleaned or None
        if previous[0] != cleaned.lower() and branch is _UNSET:
            course.git_branch = "main"
    if branch is not _UNSET:
        target = (branch or "").strip() or "main"
        if not valid_branch(target):
            raise CourseGitError(
                "Cannot link repository: Backend.Courses.Git/bind — invalid branch name."
            )
        course.git_branch = target
    if previous != ((course.git_repo or "").lower(), course.git_branch or "main"):
        course.git_sync_enabled = False
        course.git_pending_since = course.git_last_synced_at = course.git_last_sync_error = None
    if sync_enabled is not _UNSET:
        course.git_sync_enabled = sync_enabled is True
    if sync_timeout_minutes is not _UNSET:
        minutes = int(sync_timeout_minutes)
        if minutes < 1 or minutes > 1440:
            raise CourseGitError("sync_timeout_minutes must be between 1 and 1440.")
        course.git_sync_timeout_minutes = minutes
    if course.git_repo:
        # 0.1.188: only arm the lazy-sync debounce when sync is actually
        # enabled. Arming it on a sync-disabled binding was harmless
        # (`flush_due_course_syncs` filters on `git_sync_enabled`) but
        # reported a permanently "pending" course in the git payload,
        # which read as a stuck sync.
        if course.git_sync_enabled:
            if course.git_pending_since is None:
                course.git_pending_since = timezone.now()
        else:
            course.git_pending_since = None
        course.git_last_sync_error = None
    else:
        course.git_sync_enabled = False
        course.git_pending_since = None
    course.save()
    _log_course_git(
        creator, course, CourseOperationTypeChoices.GIT_BIND,
        {
            "repo": course.git_repo or "",
            "branch": course.git_branch or "",
            "sync_enabled": course.git_sync_enabled,
            "was_bound": was_bound,
        },
    )
    logger.info(
        "Course git bind: Backend.Courses.Git/bind — course id=%s '%s' "
        "bound to %s@%s (sync=%s).",
        course.id, course.title, course.git_repo or "(none)",
        course.git_branch, course.git_sync_enabled,
    )
    return course_git_payload(course)


def unlink_course_git(creator, course):
    """Clear a course's repo binding and disable sync. Writes a GIT_UNLINK
    log row and returns the fresh payload."""
    previous_repo = course.git_repo or ""
    course.git_repo = None
    course.git_sync_enabled = False
    course.git_pending_since = None
    course.git_last_synced_at = None
    course.git_last_sync_error = None
    course.save()
    _log_course_git(
        creator, course, CourseOperationTypeChoices.GIT_UNLINK,
        {"repo": previous_repo},
    )
    logger.info(
        "Course git unlink: Backend.Courses.Git/unlink — course id=%s '%s' "
        "unlinked from %s.",
        course.id, course.title, previous_repo or "(none)",
    )
    return course_git_payload(course)


def calendar_week_payload(creator, start_date=None, day_count=DEFAULT_CALENDAR_RANGE_DAYS):
    if day_count not in CALENDAR_RANGE_DAYS:
        day_count = DEFAULT_CALENDAR_RANGE_DAYS
    start = start_date or timezone.localdate()
    days = [start + timedelta(days=index) for index in range(day_count)]
    payload = {day.isoformat(): [] for day in days}

    # One-time events whose date lands inside the window, plus *every*
    # recurring series (its base occurrence may predate the window) so the
    # expander below can materialise occurrences that fall inside it.
    planner_rows = PlannerEvent.objects.filter(
        creator_id=creator,
        is_completed=False,
    ).filter(
        Q(recurrence_freq="N", event_date__gte=days[0], event_date__lte=days[-1])
        | ~Q(recurrence_freq="N")
    )
    for event in planner_rows:
        for occ_date in _expand_occurrence_dates(event, days[0], days[-1]):
            payload[occ_date.isoformat()].append(
                _occurrence_payload(event, occ_date) | {"kind": "plan", "source_id": event.id}
            )

    session_rows = NoteActivitySession.objects.filter(
        creator_id=creator,
        started_at__date__gte=days[0],
        started_at__date__lte=days[-1],
    ).select_related("note_id")
    for session in session_rows:
        payload[timezone.localtime(session.started_at).date().isoformat()].append(note_session_payload(session))

    for feed in CalendarFeed.objects.filter(creator_id=creator, is_enabled=True):
        try:
            raw_ical = read_calendar_feed(feed)
        except urllib.error.HTTPError as exc:
            logger.warning(
                "Calendar feed skipped: planner calendar / feed fetch — "
                "feed id=%s '%s' returned HTTP %s for %s",
                feed.id, feed.title, exc.code, feed.source_url or "(inline ical)",
            )
            continue
        except (urllib.error.URLError, ValueError) as exc:
            logger.warning(
                "Calendar feed skipped: planner calendar / feed fetch — "
                "feed id=%s '%s' could not be read from %s: %s",
                feed.id, feed.title, feed.source_url or "(inline ical)", exc,
            )
            continue
        except Exception as exc:  # noqa: BLE001 - last-resort so one bad feed never breaks the week
            logger.exception(
                "Calendar feed skipped: planner calendar / feed fetch — "
                "unexpected error reading feed id=%s '%s': %s",
                feed.id, feed.title, exc,
            )
            continue
        for event in parse_ical_events(raw_ical):
            starts_at = parse_ical_datetime(event.get("DTSTART", ""))
            if starts_at is None:
                continue
            ends_at = parse_ical_datetime(event.get("DTEND", "")) or (starts_at + timedelta(hours=1))
            event_date = timezone.localtime(starts_at).date()
            if event_date < days[0] or event_date > days[-1]:
                continue
            payload[event_date.isoformat()].append(
                {
                    "title": event.get("SUMMARY", feed.title),
                    "kind": "calendar",
                    "course_id": feed.course_id_id,
                    "source_id": feed.id,
                    "calendar_title": feed.title,
                    "starts_at": starts_at.isoformat(),
                    "ends_at": ends_at.isoformat(),
                }
            )

    # Upcoming, still-open deadlines (any future date) drive the urgency list.
    today = timezone.localdate()
    deadline_events = {
        event.id: event
        for event in PlannerEvent.objects.filter(
            creator_id=creator,
            recurrence_freq="N",
            event_date__gte=today,
            is_completed=False,
        ).order_by("starts_at", "event_date", "title")[:40]
    }
    active_deadlines = [
        planner_deadline_payload(event) for event in deadline_events.values()
    ]
    # Recurring series: surface only the single next upcoming occurrence
    # (within a 400-day horizon) so a weekly class doesn't flood the list.
    deadline_horizon = today + timedelta(days=400)
    for event in PlannerEvent.objects.filter(
        creator_id=creator,
        is_completed=False,
    ).exclude(recurrence_freq="N").order_by("event_date", "title"):
        next_occ = next(_expand_occurrence_dates(event, today, deadline_horizon), None)
        if next_occ is not None:
            active_deadlines.append(planner_deadline_payload(event, occ_date=next_occ))
    # Also surface events that were *completed* but still fall inside the
    # currently visible window. Checking an item in the todo list marks it
    # done in place (rendered struck-through) instead of making it vanish,
    # which previously looked like the event had been deleted.
    for event in PlannerEvent.objects.filter(
        creator_id=creator,
        event_date__gte=days[0],
        event_date__lte=days[-1],
        is_completed=True,
    ).order_by("event_date", "title")[:40]:
        if event.id not in deadline_events:
            deadline_events[event.id] = event
            active_deadlines.append(planner_deadline_payload(event))
    # Open deadlines first (by urgency), completed ones sink to the bottom.
    active_deadlines.sort(
        key=lambda item: (
            1 if item.get("is_completed") else 0,
            -float(item.get("urgency_score", 0)),
            item.get("starts_at") or "",
            item.get("title") or "",
        )
    )

    return {
        "start_date": days[0].isoformat(),
        "previous_week_start": (days[0] - timedelta(days=7)).isoformat(),
        "next_week_start": (days[0] + timedelta(days=7)).isoformat(),
        "days": [
            {
                "date": day.isoformat(),
                "events": sorted(
                    payload[day.isoformat()],
                    key=lambda item: item.get("starts_at", f"{day.isoformat()}T23:59:00"),
                ),
            }
            for day in days
        ],
        "deadlines": active_deadlines,
    }
