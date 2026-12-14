from django.shortcuts import get_object_or_404
from django.utils import timezone
from courses.models import Course
from notes.models import Note, NoteActivitySession
from planner.models import CalendarFeed, PlannerEvent
from notes.services import build_heatmap_payload, calendar_week_payload, normalize_calendar_url, note_session_payload
from .protocol import register_tool

from .tools import _ensure_own_note, _event_payload, _note_payload


# ===================================================================
# Activity / Heatmap tools
# ===================================================================


def _get_heatmap(user, creator, params):
    return build_heatmap_payload(creator)


register_tool(
    "get_heatmap",
    "Get the user's activity heatmap (contribution graph data).",
    {"type": "object", "properties": {}, "required": []},
    _get_heatmap,
)


def _get_recent_activity(user, creator, params):
    notes = Note.objects.filter(
        creator_id=creator,
        deleted_at__isnull=True,
    ).order_by("-last_edit")[:10]
    return {"recent_notes": [_note_payload(n) for n in notes]}


register_tool(
    "get_recent_activity",
    "Get the 10 most recently edited notes.",
    {"type": "object", "properties": {}, "required": []},
    _get_recent_activity,
)


# ===================================================================
# Planner event tools
# ===================================================================


def _list_events(user, creator, params):
    events = PlannerEvent.objects.filter(
        creator_id=creator,
    ).order_by("event_date", "title")
    if not params.get("include_completed", False):
        events = events.filter(is_completed=False)
    limit = min(params.get("limit", 50), 200)
    events = list(events[:limit])
    return {"events": [_event_payload(e) for e in events]}


register_tool(
    "list_events",
    "List the user's planner events (tasks/deadlines/blocks) ordered by "
    "event_date. Only incomplete (open) events by default. List before "
    "creating in bulk so you do not duplicate existing tasks.",
    {
        "type": "object",
        "properties": {
            "include_completed": {"type": "boolean", "description": "Also include completed events. Default false."},
            "limit": {"type": "integer", "description": "Max results (default 50, max 200)."},
        },
        "required": [],
    },
    _list_events,
)


def _create_event(user, creator, params):
    from notes.api_common import normalize_planner_event_window

    event = PlannerEvent.objects.create(
        creator_id=creator,
        title=params.get("title", ""),
        event_date=params.get("event_date"),
        starts_at=params.get("starts_at"),
        ends_at=params.get("ends_at"),
        difficulty_weight=params.get("difficulty_weight", 1),
        description=params.get("description", ""),
        course_id_id=params.get("course_id"),
        recurrence_freq=params.get("recurrence_freq", "N"),
        recurrence_interval=params.get("recurrence_interval", 1),
        recurrence_end_date=params.get("recurrence_end_date"),
        recurrence_count=params.get("recurrence_count"),
    )
    # Same stored-window contract as the REST create (a bare-date event
    # gets a noon one-hour window; event_date snaps to starts_at's day).
    event.refresh_from_db()
    normalize_planner_event_window(event)
    return _event_payload(event)


register_tool(
    "create_event",
    "Create a planner event (a task, deadline, or study block). For a "
    "plain task/deadline pass only `title` + `event_date`; the server "
    "assigns a default noon one-hour window so it renders on the "
    "calendar grid. Pass `starts_at`/`ends_at` only for a real timed "
    "block. New events are incomplete; they appear in the app's todo "
    "list ordered by urgency and on the week calendar.",
    {
        "type": "object",
        "properties": {
            "title": {"type": "string", "description": "Short task/event title (max 120 chars)."},
            "event_date": {"type": "string", "description": "Due/occurrence date, ISO date (YYYY-MM-DD)."},
            "starts_at": {"type": "string", "description": "Full ISO 8601 datetime (e.g. 2026-07-12T14:00:00Z), NOT a bare clock time. Optional; omit for an all-day task."},
            "ends_at": {"type": "string", "description": "Full ISO 8601 datetime. Optional; defaults to starts_at + 1 hour, and is forced after starts_at."},
            "difficulty_weight": {"type": "integer", "description": "Effort weight 1 (light) to 4 (heavy); feeds the activity heatmap. Default 1."},
            "description": {"type": "string", "description": "Optional detail shown in the event dialog (max 255 chars)."},
            "course_id": {"type": "integer", "description": "Optional owning course id (see list_courses)."},
            "recurrence_freq": {"type": "string", "enum": ["N", "W", "M", "Y"], "description": "Repeat rule: N=one-time (default), W=weekly, M=monthly, Y=yearly. event_date is the first occurrence."},
            "recurrence_interval": {"type": "integer", "description": "Repeat every N periods (default 1). Ignored when recurrence_freq=N."},
            "recurrence_end_date": {"type": ["string", "null"], "description": "ISO date the series stops on (inclusive). Optional."},
            "recurrence_count": {"type": ["integer", "null"], "description": "Total number of occurrences including the first. Optional; use this OR recurrence_end_date."},
        },
        "required": ["title", "event_date"],
    },
    _create_event,
)


def _update_event(user, creator, params):
    from notes.api_common import normalize_planner_event_window

    event = get_object_or_404(PlannerEvent, pk=params["event_id"], creator_id=creator)
    for field in (
        "title", "event_date", "starts_at", "ends_at", "difficulty_weight",
        "description", "is_completed", "recurrence_freq", "recurrence_interval",
        "recurrence_end_date", "recurrence_count",
    ):
        if field in params:
            setattr(event, field, params[field])
    if "course_id" in params:
        event.course_id_id = params["course_id"]
    if params.get("is_completed") and not event.completed_at:
        event.completed_at = timezone.now()
    if params.get("is_completed") is False:
        event.completed_at = None
    event.save()
    # Same stored-window contract as the REST PATCH.
    event.refresh_from_db()
    normalize_planner_event_window(event)
    return _event_payload(event)


register_tool(
    "update_event",
    "Update a planner event. To complete a task set `is_completed: "
    "true` (completed tasks stay visible, struck through — prefer this "
    "over delete_event); `is_completed: false` reopens it. To "
    "reschedule a timed event set `starts_at` (and `ends_at`) — the "
    "stored time window wins over `event_date`, which is snapped to "
    "starts_at's day.",
    {
        "type": "object",
        "properties": {
            "event_id": {"type": "integer", "description": "Event id from list_events / get_activity_week."},
            "title": {"type": "string"},
            "event_date": {"type": "string", "description": "ISO date (YYYY-MM-DD). Snapped to starts_at's day after save — set starts_at to actually move a timed event."},
            "starts_at": {"type": ["string", "null"], "description": "Full ISO 8601 datetime (e.g. 2026-07-12T14:00:00Z)."},
            "ends_at": {"type": ["string", "null"], "description": "Full ISO 8601 datetime; forced after starts_at."},
            "difficulty_weight": {"type": "integer", "description": "Effort weight 1-4."},
            "description": {"type": "string"},
            "course_id": {"type": ["integer", "null"], "description": "Owning course id, or null to detach."},
            "is_completed": {"type": "boolean", "description": "true completes (stamps completed_at), false reopens (clears it)."},
            "recurrence_freq": {"type": "string", "enum": ["N", "W", "M", "Y"], "description": "Repeat rule: N=one-time, W=weekly, M=monthly, Y=yearly."},
            "recurrence_interval": {"type": "integer", "description": "Repeat every N periods."},
            "recurrence_end_date": {"type": ["string", "null"], "description": "ISO date the series stops on (inclusive), or null to clear."},
            "recurrence_count": {"type": ["integer", "null"], "description": "Total occurrences including the first, or null to clear."},
        },
        "required": ["event_id"],
    },
    _update_event,
)


# ===================================================================
# Planner event delete (paired with create/update already present)
# ===================================================================


def _delete_event(user, creator, params):
    event = get_object_or_404(
        PlannerEvent, pk=params["event_id"], creator_id=creator
    )
    event.delete()
    return {"deleted": True, "event_id": params["event_id"]}


register_tool(
    "delete_event",
    "Permanently delete a planner event (no recycle bin). To finish a "
    "task keep it and set update_event `is_completed: true` instead; "
    "delete only when the user asks to remove it outright.",
    {
        "type": "object",
        "properties": {
            "event_id": {"type": "integer"},
        },
        "required": ["event_id"],
    },
    _delete_event,
)


# ===================================================================
# Activity tools (recent-notes list + weekly planner window)
# ===================================================================


def _get_activity(user, creator, params):
    limit = min(int(params.get("limit", 10)), 50)
    notes = (
        Note.objects.filter(
            creator_id=creator,
            deleted_at__isnull=True,
        )
        .select_related("course_id")
        .order_by("-last_edit")[:limit]
    )
    return {"notes": [_note_payload(n) for n in notes]}


register_tool(
    "get_activity",
    "List the authenticated user's most recently edited notes.",
    {
        "type": "object",
        "properties": {
            "limit": {
                "type": "integer",
                "minimum": 1,
                "maximum": 50,
                "description": "Max notes to return (default 10, cap 50).",
            },
        },
        "required": [],
    },
    _get_activity,
)


def _get_activity_week(user, creator, params):
    start_date = params.get("start_date")
    parsed_start = timezone.localdate()
    if start_date:
        from datetime import datetime as _dt

        try:
            parsed_start = _dt.fromisoformat(start_date).date()
        except ValueError:
            parsed_start = timezone.localdate()
    day_count = params.get("days", 7)
    return calendar_week_payload(
        creator, start_date=parsed_start, day_count=day_count
    )


register_tool(
    "get_activity_week",
    "The user's calendar window: per-day `events` (planner events with "
    "kind 'plan', calendar-feed entries with kind 'feed', work sessions) "
    "plus a `deadlines` list of open tasks sorted by urgency_score "
    "(completed ones inside the window stay, at the bottom). This is "
    "the tool for 'what is on my plate' questions and for a weekly "
    "review. Same payload the app's Activity screen renders.",
    {
        "type": "object",
        "properties": {
            "start_date": {
                "type": "string",
                "description": "Window start, ISO date (YYYY-MM-DD). Defaults to today.",
            },
            "days": {
                "type": "integer",
                "enum": [3, 7, 30],
                "description": "Window length in days (the app's 3-day / week / month ranges). Default 7; other values fall back to 7.",
            },
        },
        "required": [],
    },
    _get_activity_week,
)


# ===================================================================
# Note session tools (start/end work-session on a note)
# ===================================================================


def _list_note_sessions(user, creator, params):
    qs = NoteActivitySession.objects.filter(creator_id=creator)
    if params.get("note_id"):
        qs = qs.filter(note_id_id=params["note_id"])
    qs = qs.order_by("-started_at", "-id")[: min(int(params.get("limit", 50)), 200)]
    return {"sessions": [note_session_payload(s) for s in qs]}


register_tool(
    "list_note_sessions",
    "List the user's note activity sessions, optionally filtered by note.",
    {
        "type": "object",
        "properties": {
            "note_id": {"type": "integer"},
            "limit": {"type": "integer", "minimum": 1, "maximum": 200},
        },
        "required": [],
    },
    _list_note_sessions,
)


def _create_note_session(user, creator, params):
    note = _ensure_own_note(user, creator, params["note_id"])
    session = NoteActivitySession.objects.create(
        creator_id=creator,
        note_id=note,
        title=params.get("title") or note.title,
        summary=(params.get("summary") or (note.description or ""))[:255],
        started_at=timezone.now(),
    )
    return note_session_payload(session)


register_tool(
    "create_note_session",
    "Start a new note activity session. `started_at` is always set to "
    "the current server time.",
    {
        "type": "object",
        "properties": {
            "note_id": {"type": "integer"},
            "title": {"type": "string"},
            "summary": {"type": "string"},
        },
        "required": ["note_id"],
    },
    _create_note_session,
)


def _end_note_session(user, creator, params):
    session = get_object_or_404(
        NoteActivitySession,
        pk=params["session_id"],
        creator_id=creator,
    )
    if "title" in params:
        session.title = params["title"]
    if "summary" in params:
        session.summary = params["summary"][:255]
    session.ended_at = timezone.now()
    session.save()
    return note_session_payload(session)


register_tool(
    "end_note_session",
    "Mark a note activity session finished by setting `ended_at` to now.",
    {
        "type": "object",
        "properties": {
            "session_id": {"type": "integer"},
            "title": {"type": "string"},
            "summary": {"type": "string"},
        },
        "required": ["session_id"],
    },
    _end_note_session,
)


# ===================================================================
# Calendar feed tools (iCal imports + subscribed Google Calendar URLs)
# ===================================================================


def _calendar_feed_payload(feed):
    return {
        "id": feed.id,
        "title": feed.title,
        "source_kind": feed.source_kind,
        "source_url": feed.source_url or "",
        "is_enabled": feed.is_enabled,
        "course_id": feed.course_id_id,
        "last_sync": feed.last_sync.isoformat() if feed.last_sync else None,
    }


def _list_calendar_feeds(user, creator, params):
    feeds = CalendarFeed.objects.filter(creator_id=creator).order_by("title", "id")
    return {"feeds": [_calendar_feed_payload(f) for f in feeds]}


register_tool(
    "list_calendar_feeds",
    "List the authenticated user's calendar feeds (imported iCal + "
    "subscribed URLs).",
    {"type": "object", "properties": {}, "required": []},
    _list_calendar_feeds,
)


def _create_calendar_feed(user, creator, params):
    course = None
    if params.get("course_id") is not None:
        course = get_object_or_404(Course, pk=params["course_id"])
    source_url = params.get("source_url") or ""
    if source_url:
        source_url = normalize_calendar_url(source_url)
    feed = CalendarFeed.objects.create(
        creator_id=creator,
        course_id=course,
        title=params["title"],
        source_kind=params.get("source_kind", "I"),
        source_url=source_url,
        raw_ical=params.get("raw_ical") or "",
        is_enabled=bool(params.get("is_enabled", True)),
    )
    return _calendar_feed_payload(feed)


register_tool(
    "create_calendar_feed",
    "Create a calendar feed shown in the week calendar. `source_kind`="
    "'I' for a one-shot iCal paste (supply `raw_ical`); 'S' for a "
    "subscribed URL that is refetched (supply `source_url` — use the "
    "calendar's secret/private iCal address; a 'public' Google Calendar "
    "page URL returns HTML and will not parse).",
    {
        "type": "object",
        "properties": {
            "title": {"type": "string"},
            "source_kind": {"type": "string", "enum": ["I", "S"]},
            "source_url": {"type": "string"},
            "raw_ical": {"type": "string"},
            "is_enabled": {"type": "boolean"},
            "course_id": {"type": ["integer", "null"]},
        },
        "required": ["title"],
    },
    _create_calendar_feed,
)


def _update_calendar_feed(user, creator, params):
    feed = get_object_or_404(CalendarFeed, pk=params["feed_id"], creator_id=creator)
    for field in ("title", "source_kind", "raw_ical", "is_enabled"):
        if field in params:
            setattr(feed, field, params[field])
    if "source_url" in params:
        feed.source_url = (
            normalize_calendar_url(params["source_url"])
            if params["source_url"]
            else ""
        )
    if "course_id" in params:
        feed.course_id = (
            get_object_or_404(Course, pk=params["course_id"])
            if params["course_id"] is not None
            else None
        )
    feed.save()
    return _calendar_feed_payload(feed)


register_tool(
    "update_calendar_feed",
    "Update a calendar feed's fields.",
    {
        "type": "object",
        "properties": {
            "feed_id": {"type": "integer"},
            "title": {"type": "string"},
            "source_kind": {"type": "string", "enum": ["I", "S"]},
            "source_url": {"type": "string"},
            "raw_ical": {"type": "string"},
            "is_enabled": {"type": "boolean"},
            "course_id": {"type": ["integer", "null"]},
        },
        "required": ["feed_id"],
    },
    _update_calendar_feed,
)


def _delete_calendar_feed(user, creator, params):
    feed = get_object_or_404(CalendarFeed, pk=params["feed_id"], creator_id=creator)
    feed.delete()
    return {"deleted": True, "feed_id": params["feed_id"]}


register_tool(
    "delete_calendar_feed",
    "Delete a calendar feed.",
    {
        "type": "object",
        "properties": {
            "feed_id": {"type": "integer"},
        },
        "required": ["feed_id"],
    },
    _delete_calendar_feed,
)
