"""Course ↔ GitHub import/sync using the owner's GitHub App installation.

The App installation token (from ``creators.services.github_sync``) grants
access to every repo the App was installed on, so the same token that
backs profile-sync also reads/writes a course's own repo. This module is
the course-git counterpart of ``github_sync``:

- ``import_course_from_repo`` pulls the repo's markdown, parses it with
  the adapter (``courses.course_repo``), and creates/updates the course's
  notes (remembering each note's ``git_path`` for round-trip).
- The network fetch is isolated in ``fetch_course_repo`` so tests can
  mock it with a synthetic file tree.

MDX expressions and imports remain inert source text.
"""

from __future__ import annotations

import base64
import hashlib
import json
import logging
from urllib.parse import quote

import requests
import yaml

from django.db import transaction
from django.utils import timezone

from courses.course_repo import (
    CONFIG_FILENAME,
    compose_markdown,
    content_path,
    load_course_config,
    load_frontmatter_dict,
    parse_course_repo,
    safe_course_path,
    valid_branch,
    valid_course_repo,
)
from courses.course_package import course_notes, document_frontmatter, document_paths, starter_files
from courses.models import Course, CourseOperationLog, CourseOperationTypeChoices
from creators.models import GithubIntegration
from creators.services import github_sync
from notes.models import Note
from notechondria.utils import generate_unique_id

logger = logging.getLogger("notechondria.courses.git")

GITHUB_API = github_sync.GITHUB_API

# Safety caps so a pathological repo can't exhaust memory / rate limits.
MAX_MARKDOWN_FILES = 2000
MAX_FILE_BYTES = 512 * 1024


class CourseGitServiceError(RuntimeError):
    """Import/sync could not proceed (no App installation, repo not
    reachable, etc.). Callers map this to a 400 / tool error."""


def integration_for(course):
    if not valid_course_repo(course.git_repo or "") or not valid_branch(course.git_branch or "main"):
        raise CourseGitServiceError(
            "Course unavailable: Backend.Courses.Git/connect — select a GitHub repository and branch."
        )
    integration = GithubIntegration.objects.filter(creator=course.creator_id, installation_verified=True).first()
    if integration is None:
        raise CourseGitServiceError(
            "Course unavailable: Backend.Courses.Git/connect — connect your GitHub account first."
        )
    if integration.repo_full_name.lower() == course.git_repo.lower():
        raise CourseGitServiceError(
            "Course unavailable: Backend.Courses.Git/connect — select a repository separate from the account backup."
        )
    return integration


def _headers(integration):
    try:
        return github_sync.github_request_headers(github_sync.installation_token(integration))
    except github_sync.GithubSyncError as exc:
        raise CourseGitServiceError(
            "Repository unavailable: Backend.Courses.Git/connect — GitHub App authorization failed."
        ) from exc


def _request(method, url, headers, **kwargs):
    try:
        resp = method(url, headers=headers, timeout=30, **kwargs)
        if 200 <= resp.status_code < 300:
            return resp.json()
    except requests.RequestException as exc:
        raise CourseGitServiceError(
            "Repository unavailable: Backend.Courses.Git/request — GitHub request failed."
        ) from exc
    raise CourseGitServiceError(
        f"Repository unavailable: Backend.Courses.Git/request — GitHub returned {resp.status_code}."
    )


def _blob(base, entry, headers):
    data = _request(requests.get, f"{base}/blobs/{entry['sha']}", headers)
    try:
        if data.get("encoding") == "base64":
            return base64.b64decode(data["content"]).decode("utf-8")
    except (KeyError, TypeError, ValueError):
        pass
    raise CourseGitServiceError(
        "File unavailable: Backend.Courses.Git/read — expected UTF-8 text from GitHub."
    )


def _snapshot(base, ref, headers):
    """Read the config and eligible file identities from one immutable tree."""
    data = _request(requests.get, f"{base}/trees/{quote(ref, safe='')}?recursive=1", headers)
    if data.get("truncated") or "tree" not in data:
        raise CourseGitServiceError(
            "Repository unavailable: Backend.Courses.Git/read — incomplete file tree."
        )
    entries = {
        e["path"]: e for e in data["tree"]
        if e["type"] == "blob" and e.get("mode", "100644") in ("100644", "100755")
    }
    if {"manifest.json", "profile/creator.json", "profile/settings.json"} <= entries.keys():
        raise CourseGitServiceError(
            "Repository unavailable: Backend.Courses.Git/read — this repository contains an account backup."
        )
    config = entries.get(CONFIG_FILENAME)
    if any(e["path"] == CONFIG_FILENAME for e in data["tree"]) and (
        config is None or config.get("size", 0) > MAX_FILE_BYTES
    ):
        raise CourseGitServiceError(
            "Configuration unavailable: Backend.Courses.Git/read — expected a regular YAML file under 512 KiB."
        )
    return _blob(base, config, headers) if config else None, entries


def fetch_course_repo(integration, repo: str, branch: str):
    """Return ``(config_text, files, all_paths)`` for a repo, where
    ``files`` maps repo-relative path -> text for **markdown files only**.
    Uses the App installation token. Isolated for mockability."""
    headers = _headers(integration)

    base = f"{GITHUB_API}/repos/{repo}/git"
    config_text, entries = _snapshot(base, branch, headers)
    files: dict[str, str] = {}
    for path, entry in entries.items():
        if not safe_course_path(path) or (entry.get("size") or 0) > MAX_FILE_BYTES:
            continue
        if len(files) >= MAX_MARKDOWN_FILES:
            break
        files[path] = _blob(base, entry, headers)
    return config_text, files, list(entries)


def import_course_from_repo(course, *, preview=False, revision=None) -> dict:
    """Pull the bound repo's markdown into the course's notes. Idempotent:
    notes are matched by ``git_path`` (created if new, updated if the
    title/content changed). Returns a summary and writes a GIT_IMPORT log."""
    if not preview and not revision:
        raise CourseGitServiceError(
            "Import stopped: Backend.Courses.Git/import — preview the course and supply its revision."
        )
    integration = integration_for(course)
    branch = course.git_branch or "main"
    config_text, files, all_paths = fetch_course_repo(integration, course.git_repo, branch)
    try:
        config = load_course_config(config_text, repo_name=course.git_repo, paths=all_paths)
        parsed = parse_course_repo(files, config)
    except (yaml.YAMLError, AttributeError, KeyError, TypeError, ValueError) as exc:
        raise CourseGitServiceError(
            "Import stopped: Backend.Courses.Git/import — check notechondria.course.yaml and frontmatter."
        ) from exc
    return apply_documents(course, parsed, preview=preview, revision=revision)


def seed_course(course, *, chinese=False):
    files = starter_files(course.title, chinese=chinese)
    config = load_course_config(files.pop(CONFIG_FILENAME))
    apply_documents(course, parse_course_repo(files, config))


@transaction.atomic
def apply_documents(course, parsed, *, preview=False, revision=None):
    """Use one path for template creation, preview and confirmed imports."""
    from notes.api_common import create_blocks_from_markdown, replace_note_blocks
    from notes.services import ensure_note_name, snapshot_note_version

    locked = Course.objects.select_for_update().get(pk=course.pk)
    if (locked.creator_id_id, locked.git_repo, locked.git_branch) != (
        course.creator_id_id, course.git_repo, course.git_branch,
    ):
        raise CourseGitServiceError(
            "Import stopped: Backend.Courses.Git/import — course binding changed. Preview again."
        )
    creator, branch = course.creator_id, course.git_branch or "main"
    existing = document_paths(course_notes(course).select_for_update())
    state = [course.pk, course.git_repo, branch, parsed, [
        (p, n.pk, n.last_edit) for p, n in existing.items()
    ]]
    try:
        digest = hashlib.sha256(json.dumps(state, default=str, ensure_ascii=False).encode()).hexdigest()
    except (TypeError, ValueError, RecursionError) as exc:
        raise CourseGitServiceError(
            "Import stopped: Backend.Courses.Git/import — unsupported YAML metadata."
        ) from exc
    if revision is not None and revision != digest:
        raise CourseGitServiceError(
            "Import stopped: Backend.Courses.Git/import — files changed since preview. Preview again."
        )

    created = updated = 0
    for module_index, module in enumerate(parsed["modules"], 1):
        for note_index, item in enumerate(module["notes"], 1):
            path = item["path"]
            if not safe_course_path(path):
                continue
            meta = item.get("frontmatter") or {}
            fields = {
                "git_path": path,
                "title": (item["title"] or "Untitled")[:100],
                "content": item["markdown"],
                "custom_meta": json.dumps(meta, default=str),
                "module": (module.get("title") or "")[:160],
                "sort_order": module_index * 1000 + note_index,
            }
            note = existing.get(path)
            if meta.get("format") in ("note", "post"):
                metadata = load_frontmatter_dict(note.metadata_json) if note else {}
                if metadata.get("format") != meta["format"]:
                    fields["metadata_json"] = json.dumps({**metadata, "format": meta["format"]})
            if note is None:
                created += 1
                if preview:
                    continue
                write_blocks = create_blocks_from_markdown
                note = Note(
                    course_id=course, creator_id=creator,
                    editor_mode="G", sharing_id=generate_unique_id(Note, "sharing_id"),
                )
            else:
                # Export pads the YAML block and terminates the Markdown.
                # Linking an ordinary note must preserve its original body.
                if fields["content"].strip("\n") == note.content.strip("\n"):
                    fields["content"] = note.content
                if note.name and all(getattr(note, k) == v for k, v in fields.items()):
                    continue
                updated += 1
                if preview:
                    continue
                snapshot_note_version(note, reason="git_import")
                write_blocks = replace_note_blocks if (
                    note.content != fields["content"] or note.title != fields["title"]
                ) else None
            for key, value in fields.items():
                setattr(note, key, value)
            if not note.name:
                ensure_note_name(note)
            note.save()
            if write_blocks:
                write_blocks(note, creator, note.content)

    summary = {
        "repo": course.git_repo,
        "branch": branch,
        "modules": len(parsed["modules"]),
        "note_count": parsed["note_count"],
        "created": created,
        "updated": updated,
        "warnings": parsed["warnings"],
    }
    if preview:
        return {
            **summary, "revision": digest,
            "sections": [m["title"] for m in parsed["modules"]],
        }
    if not course.git_repo:
        return summary
    CourseOperationLog.objects.create(
        creator_id=creator,
        course_id=course,
        operation_type=CourseOperationTypeChoices.GIT_IMPORT,
        metadata_json=json.dumps(
            {k: summary[k] for k in ("repo", "branch", "created", "updated", "note_count")},
            sort_keys=True,
        ),
    )
    logger.info(
        "Course git import: Backend.Courses.Git/import — course id=%s '%s' "
        "from %s@%s (created=%s updated=%s of %s).",
        course.id, course.title, course.git_repo, branch,
        created, updated, parsed["note_count"],
    )
    return summary


# ---------------------------------------------------------------------------
# Sync (course notes -> repo markdown), lazy-on-request
# ---------------------------------------------------------------------------

def serialize_course_for_sync(course) -> dict[str, str]:
    """Map the course's git-backed notes to ``{repo_path: markdown}``. The
    file's original frontmatter (stored in ``custom_meta`` on import) is
    re-emitted so sync doesn't strip rendering metadata. Only notes with a
    Markdown or MDX path are written — nothing else in the repo is touched."""
    files: dict[str, str] = {}
    notes = course_notes(course).exclude(git_path__isnull=True).exclude(git_path="")
    for note in notes:
        if not safe_course_path(note.git_path):
            continue
        if note.git_path in files:
            raise CourseGitServiceError(
                "Sync stopped: Backend.Courses.Git/sync — multiple notes target the same file."
            )
        files[note.git_path] = compose_markdown(document_frontmatter(note), note.content)
    return files


def _commit_files(integration, repo: str, branch: str, files: dict[str, str], message: str) -> str:
    """Write every mapped markdown file as ONE atomic commit via the Git
    Data API: build a tree on top of the branch's current tree (so files we
    don't manage are untouched), create a single commit, and fast-forward
    the ref. Returns the new commit sha, or ``""`` when nothing changed.

    This replaces the 0.1.174 per-file Contents API loop, which made one
    commit *per file* — for a large course (e.g. 193 notes) that was 193
    sequential round-trips: it blew past the request/gateway timeout,
    could be killed mid-run (partial, non-atomic push), and flooded the
    repo history. The Git Data API needs a fixed handful of calls
    regardless of file count."""
    headers = _headers(integration)
    git_base = f"{GITHUB_API}/repos/{repo}/git"

    ref = _request(requests.get, f"{git_base}/ref/heads/{quote(branch)}", headers)
    base_commit_sha = (ref.get("object") or {}).get("sha")
    if not base_commit_sha:
        raise CourseGitServiceError("Sync stopped: Backend.Courses.Git/sync — the branch has no commits.")
    base = _request(requests.get, f"{git_base}/commits/{base_commit_sha}", headers)
    base_tree_sha = (base.get("tree") or {}).get("sha")
    if not base_tree_sha:
        raise CourseGitServiceError("Sync stopped: Backend.Courses.Git/sync — missing repository tree.")

    # Check permissions at the exact parent commit, not at the last import.
    # Filter in place so reported sync counts reflect only eligible files.
    config_text, entries = _snapshot(git_base, base_tree_sha, headers)
    try:
        config = load_course_config(config_text, repo_name=repo, paths=list(entries))
        for path in list(files):
            if path not in entries or not content_path(path, config, write=True):
                del files[path]
    except (yaml.YAMLError, AttributeError, KeyError, TypeError, ValueError) as exc:
        raise CourseGitServiceError(
            "Sync stopped: Backend.Courses.Git/sync — check notechondria.course.yaml."
        ) from exc
    if not files:
        return ""
    tree_entries = [
        {"path": path, "mode": entries[path].get("mode", "100644"), "type": "blob", "content": text}
        for path, text in files.items()
    ]
    new_tree = _request(requests.post, f"{git_base}/trees", headers, json={
        "base_tree": base_tree_sha, "tree": tree_entries,
    })
    if new_tree.get("sha") == base_tree_sha:
        # Recomposed markdown is byte-identical to the repo — don't create
        # an empty commit.
        return ""

    commit = _request(requests.post, f"{git_base}/commits", headers, json={
        "message": message,
        "tree": new_tree["sha"],
        "parents": [base_commit_sha],
    })
    new_commit_sha = commit.get("sha")
    if not new_commit_sha:
        raise CourseGitServiceError("Sync stopped: Backend.Courses.Git/sync — missing commit SHA.")
    _request(requests.patch, f"{git_base}/refs/heads/{quote(branch)}", headers, json={"sha": new_commit_sha})
    return new_commit_sha


def sync_course_to_repo(course) -> dict:
    """Push the course's notes back to its bound repo (markdown only) and
    update the sync bookkeeping. Clears ``git_pending_since`` on success;
    records ``git_last_sync_error`` and re-raises on failure."""
    if not course.git_sync_enabled:
        raise CourseGitServiceError(
            "Sync stopped: Backend.Courses.Git/sync — enable repository writes for this course first."
        )
    creator = course.creator_id
    integration = integration_for(course)
    branch = course.git_branch or "main"
    message = f"notechondria: sync course '{course.title}'"
    try:
        files = serialize_course_for_sync(course)
        sha = _commit_files(integration, course.git_repo, branch, files, message) if files else ""
    except CourseGitServiceError as exc:
        course.git_last_sync_error = str(exc)[:512]
        course.save(update_fields=["git_last_sync_error"])
        raise
    course.git_pending_since = None
    course.git_last_synced_at = timezone.now()
    course.git_last_sync_error = None
    course.save(update_fields=["git_pending_since", "git_last_synced_at", "git_last_sync_error"])
    CourseOperationLog.objects.create(
        creator_id=creator,
        course_id=course,
        operation_type=CourseOperationTypeChoices.GIT_SYNC,
        metadata_json=json.dumps({"repo": course.git_repo, "branch": branch, "files": len(files)}, sort_keys=True),
    )
    logger.info(
        "Course git sync: Backend.Courses.Git/sync — course id=%s '%s' -> "
        "%s@%s (%s files, sha=%s).",
        course.id, course.title, course.git_repo, branch, len(files), sha,
    )
    return {"repo": course.git_repo, "branch": branch, "files": len(files), "commit_sha": sha}


def mark_course_pending(course) -> None:
    """Arm the lazy-sync debounce: called when a bound, sync-enabled
    course's content changes. Sets ``git_pending_since`` if not already
    armed (so the timer measures 'time since the FIRST unsynced edit'…
    actually since the latest arm — re-armed only when clear)."""
    if not (course.git_sync_enabled and course.git_repo):
        return
    if course.git_pending_since is None:
        course.git_pending_since = timezone.now()
        course.save(update_fields=["git_pending_since"])


def flush_due_course_syncs(creator, *, limit: int = 3) -> int:
    """Lazy-on-request hook: push any of this creator's bound courses whose
    debounce has elapsed. Row-locked so concurrent requests can't double
    push; best-effort (a failing course records its error and is skipped,
    never breaking the caller). Returns the number synced."""
    from datetime import timedelta

    now = timezone.now()
    candidates = list(
        Course.objects.filter(
            creator_id=creator,
            git_sync_enabled=True,
            git_pending_since__isnull=False,
        ).exclude(git_repo__isnull=True).exclude(git_repo="")[: max(1, limit) * 4]
    )
    synced = 0
    for course in candidates:
        if synced >= limit:
            break
        due_at = course.git_pending_since + timedelta(minutes=course.git_sync_timeout_minutes or 5)
        if due_at > now:
            continue
        try:
            with transaction.atomic():
                locked = (
                    Course.objects.select_for_update()
                    .filter(pk=course.pk, creator_id=creator, git_sync_enabled=True,
                            git_pending_since=course.git_pending_since)
                    .first()
                )
                if locked is None:
                    continue  # another request already flushed it
                sync_course_to_repo(locked)
                synced += 1
        except CourseGitServiceError as exc:
            logger.warning(
                "Course git sync skipped: Backend.Courses.Git/flush — course "
                "id=%s: %s", course.pk, exc,
            )
        except Exception as exc:  # noqa: BLE001 - never break the request
            logger.exception(
                "Course git sync error: Backend.Courses.Git/flush — course "
                "id=%s: %s", course.pk, exc,
            )
    return synced
