# Notes, courses and bookmarks

The Django notes app serves the [Editor](../client/editor_app.md), [Library](../client/planner_app.md) and [Portal](../client/portal_app.md). Start with the [API contract](../api/backend_api_spec.md) for request examples, response fields and fixture names. `backend/notechondria/api_urls.py` defines the routes under `/api/v1/`.

## Models

| Source under `backend/` | Records | Purpose |
| --- | --- | --- |
| `notes/models.py` | `Note`, `NoteBlock`, `NoteIndex` | Markdown, structured blocks, order, metadata, author, optional course and linked replies |
| `notes/models.py` | `NoteAttachment`, `NoteVersion`, `RecycleBinEntry` | Uploaded files, snapshots and recoverable deletions |
| `notes/models.py` | `Bookmark` | One saved link per creator and note, with a creation timestamp |
| `courses/models.py` | `Course`, `CourseMedia`, `CourseSubscription`, `CourseOperationLog` | Collections, cover media, subscriptions, ownership and GitHub binding |
| `planner/models.py`, `notes/models.py` | `PlannerEvent`, `CalendarFeed`, `HeatmapActivity`, `NoteActivitySession` | Legacy planner and session data |

## Discovery and visibility

`FrontPageApiView` in `notes/api_courses.py` provides public `GET front-page/` and `GET health/`. The front page selects up to six courses with active public notes. The first one supplies `default_course`, or `null` if there are none. The twelve most recently edited active public notes supply `recommended_notes` and the first six supply `recent_notes`. The response omits heatmaps and upcoming events for all readers.

Portal uses the paginated [notes list](../api/backend_api_spec.md#notes-versions-and-bookmarks) for discovery. Anonymous requests see public notes. Signed-in users can request their own notes or add other authors' public notes with `scope=all`. A short post uses the note model and carries `format: post` in its summary. Replies use `note_type: C` and `source_note`.

Course metadata is publicly readable. The course note list shows non-owners public notes. Active subscribers can also read a private course note by its direct link. A private subscription sets the subscription’s `is_private` flag and leaves note ownership and publication settings unchanged.

## Bookmarks and reading history

`notes/bookmarks.py` handles authenticated `GET bookmarks/` and `PATCH bookmarks/`. The server returns readable, active notes ordered by the time the user bookmarked them. It checks access again on refresh. Bookmarking a note cannot grant access or change its visibility.

[Reading history](../client/notechondria_shared.md#reading-history-and-bookmarks) belongs to the client. The server stores note versions separately for editing and recovery.

## Courses

- A course is a category in Editor and a collection in Library and Portal. An uncategorized note has `course_id = NULL`. Deleting a course leaves its notes uncategorized.
- Transferring a course changes the course owner, preserves note authors and clears the former owner's GitHub binding.
- `courses/course_package.py` generates the template and exports course files. `courses/git_service.py` handles repository reads, previews and writes. The [course guide](../integrations/course-repo-format.md) describes file matching, revision checks and write permissions.
- The [GitHub account backup](../integrations/github-sync.md) uses a separate repository. A course import reads the bound cloud repository. An offline [folder restore](../export_format_v1.md) uses a local archive.

## Notes

`notes/api.py` handles the note list, details, updates, blocks, attachments, covers and recycle bin. A UUID gives a stable link even if the title changes. The `name` field identifies a note within its course. An imported file's `git_path` preserves the repository mapping.

The owner can inspect up to twelve snapshots per note. `snapshot_note_version` stores the title, description, content, metadata, editor mode and reason. Restoring a version first saves a `before_restore` snapshot, then restores the selected content and rebuilds the blocks.

Deleting a note sets `deleted_at` and makes the note private. Its active replies become private. The recycle bin supports restoring a note or permanently emptying the owner's deleted notes.

## Compatibility routes

The current apps have no Activity dashboard, calendar subscription screen or deadline tracker. `notes/api_planner.py` retains the [older endpoints](../api/backend_api_spec.md#compatibility-routes) for existing clients. `GET activity/` lists up to ten recently edited notes. It does not provide reading history.

For older calendar imports, `normalize_calendar_url` handles Google Calendar share URLs. `read_calendar_feed` uses uploaded iCalendar text when present or retrieves the configured URL. The create response includes an import summary. Portable archives omit subscription URLs.

## Initial content

The [Casdoor account flow](creators.md) calls `seed_welcome_note` in `notes/services.py`. It adds an uncategorized welcome note only if the creator has no active notes.

`notes/management/commands/bootstrap_platform.py` reads the administrator settings from `DJANGO_SUPERUSER_*`. It skips administrator creation when the password is absent. The optional sample catalog requires `BOOTSTRAP_SAMPLE_CONTENT=1` or `--with-sample-content`.
