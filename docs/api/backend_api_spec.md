# Backend API specification

All paths below are relative to `/api/v1/`. Send JSON unless a row specifies multipart. Tables give the successful status and shape for each of the 42 Django contract cases. Each fixture name identifies a JSON file under `frontend/notechondria_shared/test/fixtures/api_v1/`. Request fields in the tables are examples from those files. The full examples include nested values, nullable fields and file data.

`backend/notes/test_api_contract.py` replaces the fixture placeholders with seeded IDs, sends the requests, and compares status, object keys and JSON types with the live serializers. It accepts null on either side and compares the first item of nonempty lists. Keys beginning with `_` are fixture metadata. See `backend/notechondria/api_urls.py` for the route table.

## Connection and authentication

| Fixture | Request | Response |
| --- | --- | --- |
| `handshake` | `GET handshake/` | 200 `{service, api_version, version, min_frontend_version, capabilities, build, storage}` |
| `ping` | `GET ping/` | 200 `{pong, service, timestamp}` |
| `casdoor_config` | `GET auth/casdoor/config/` | 200 `{"configured":false}` when disabled. Enabled servers also return `endpoint`, `client_id`, `organization`, `application` and `signin_url`. |
| `settings` | `GET settings/` | 200 Settings |
| `settings_update` | `PATCH settings/` with `motto, last_seen_versions` | 200 Settings |
| `settings_avatar` | `PATCH settings/` multipart `avatar, motto` | 200 Settings |

`GET health/` returns `{"status":"ok"}`. Sign-up, verification and password recovery use [Casdoor](../integrations/casdoor-migration.md). Send `code` and optional `state` to `POST auth/casdoor/exchange/`. Complete any link challenge with `POST auth/casdoor/link/bind/` or `POST auth/casdoor/link/create/`. Signed-in users can `POST auth/casdoor/bind/` or `DELETE auth/casdoor/unlink/`.

Use `Authorization: Bearer <jwt>` for Casdoor. The existing-account fallback `POST auth/login/` takes `email` (or `identifier` or `username`) and `password` and supplies a DRF token for `Authorization: Token <token>`. `POST auth/rotate-api-key/` rotates the separate MCP key.

The `session` and `logout` fixtures describe the local folder transport and are excluded from the 42 cases. On Django, authenticated `GET auth/session/` returns `{"authenticated":true,"user":{…}}` without a token. `POST auth/logout/` clears the Django session if present and returns 204. Discard the client token on sign-out. The shared DRF token survives and Casdoor manages external session revocation.

Settings include `username, first_name, last_name, email, is_staff, is_superuser, motto, social_link, display_name, image_url, avatar_url, image_upload_url, editor_mode, theme_preset, theme_mode, api_key_prefix, api_base_url, mcp_skill_md, uncategorized_folder_name, casdoor_linked, casdoor_profile_synced_at, app_settings, app_settings_updated_at, last_seen_versions`. The folder transport leaves device preferences on the device, as listed under `_folder_omits` in `settings.json`.

## Courses and discovery

| Fixture | Request | Response |
| --- | --- | --- |
| `front_page` | `GET front-page/` | 200 `{default_course, carousel_courses, recent_notes, recommended_notes, collections}` |
| `courses_list` | `GET courses/` | 200 Course list |
| `course_create` | `POST courses/` with `title, description, client_course_id` | 201 Course |
| `course_update` | `PATCH courses/{course_id}/` with `title, color_hue` | 200 Course |
| `course_reorder` | `POST courses/reorder/` with `course_ids` | 200 Course list |
| `course_notes_page` | `GET courses/{course_id}/notes/?limit=10&offset=0` | 200 Page of summaries |

A Course has `id, client_course_id, slug, title, description, cover_image_url, icon, color_hue, sort_order, owner, subscriber_count, is_subscribed, is_private_subscription, last_opened_at, recent_notes, media, git`. Only the owner can see the Git binding. Course metadata is publicly readable. The front page lists courses with public notes, with a nullable `default_course`. The course notes list returns public notes to non-owners.

`GET` and owner `DELETE` use `courses/{course_id}/`. Under that path, `POST subscribe/` creates a regular subscription or clears the private flag, `POST subscribe-private/` keeps the subscription private, and `DELETE subscribe/` deactivates it. Other actions include `POST open/` and `POST transfer/`. Admins can `POST admin/template-courses/restore/`.

To create a course with two starter notes, send `{"title":"Physics","from_template":true,"template_locale":"en"}` to `POST courses/`. See [course import and export](../integrations/course-repo-format.md) for `export/`, `git/`, `git/import/` and `git/sync/` and [GitHub setup](../integrations/github-sync.md) for `integrations/github/`.

## Notes, versions and bookmarks

| Fixture | Request | Response |
| --- | --- | --- |
| `notes_list` | `GET notes/` | 200 Summary list |
| `notes_search` | `GET notes/?q=contract` | 200 Ranked summary list |
| `notes_page` | `GET notes/?limit=20&offset=0&scope=personal` | 200 Page of summaries |
| `note_create` | `POST notes/` with `title, content, course_id, client_draft_id, editor_mode` | 201 Detail |
| `note_detail` | `GET notes/{note_id}/` | 200 Detail plus `can_edit` |
| `note_by_uuid` | `GET notes/uuid/{note_uuid}/` | 200 Detail plus `can_edit` |
| `note_update` | `PATCH notes/{note_id}/` with `title, content, is_public` | 200 Detail |
| `note_history` | `GET notes/{note_id}/history/` | 200 Up to 12 versions |
| `note_snapshot` | `POST notes/{note_id}/snapshot/` with `{"reason":"manual"}` | 201 Version |
| `note_restore_version` | `POST notes/{note_id}/restore/{version_id}/` | 200 Detail |
| `deleted_notes` | `GET notes/deleted/` | 200 Summaries plus `deleted_at, recycle_bin_entry_id` |
| `note_restore` | `POST notes/{note_id}/restore/` | 200 Detail |
| `trash_empty` | `DELETE notes/deleted/empty/` | 200 `{count, deleted_count}` |

- A Summary has `id, uuid, name, git_path, module, title, description, excerpt, preview_lines, editor_mode, note_type, is_public, last_edit, date_created, course_id, course, author, source_note_uuid, cover_image_url`. Posts additionally carry `"format":"post"`.
- Detail adds `blocks, content, metadata_json, custom_meta`. A Version has `id, title, description, content, metadata_json, editor_mode, reason, label, date_created`.
- Supplying `limit` (1–100) to either notes list returns a Page `{results, total, offset, limit, has_more}`. Omitting it returns a bare list. `GET notes/` defaults to the user's own notes. `scope=private` or `public` filters those notes. `scope=all` adds other authors' public notes. Anonymous readers see public notes only. `course_id=none` selects uncategorized notes.
- Note detail also allows active course subscribers to read a private course note by link. Owners can `PATCH` or `DELETE` by ID or UUID. Reusing the owner's `client_draft_id` on note creation or `client_course_id` on course creation updates the matching record and returns 200.
- Authenticated `GET bookmarks/` returns readable summaries, most recently bookmarked first. `PATCH bookmarks/` accepts e.g. `{"add":[12],"remove":[7]}` and returns the updated list. Each array accepts up to 500 positive note IDs. Removals run first. Unreadable or deleted notes are skipped. Reading history stays on the device, separate from saved note versions.

## Media and blocks

| Fixture | Request | Response |
| --- | --- | --- |
| `attachments_list` | `GET notes/{note_id}/attachments/` | 200 Attachment list |
| `attachments_by_uuid` | `GET notes/uuid/{note_uuid}/attachments/` | 200 Attachment list |
| `attachment_upload` | `POST notes/{note_id}/attachments/` multipart `file` | 201 Attachment |
| `attachment_delete` | `DELETE notes/{note_id}/attachments/{attachment_id}/` | 204 Empty |
| `note_cover_upload` | `POST notes/{note_id}/cover/` multipart `cover` | 200 Summary |
| `note_cover_delete` | `DELETE notes/{note_id}/cover/` | 200 Summary |

An Attachment has `id, note_id, original_filename, file_size, content_type, url, date_created`. Attachment upload and deletion also accept the UUID route. Blocks use `POST notes/{note_id}/blocks/`, `PATCH` or `DELETE blocks/{block_id}/` and `POST notes/{note_id}/reorder/` with `ordered_block_ids`.

## Compatibility routes

These APIs support older clients and saved planner data. The knowledge feed omits heatmaps and upcoming events.

| Fixture | Request | Response |
| --- | --- | --- |
| `activity_list` | `GET activity/` | 200 Up to ten summaries, empty for anonymous users |
| `activity_week` | `GET activity/week/?start_date=2027-01-12` | 200 `{start_date, previous_week_start, next_week_start, days, deadlines}` |
| `planner_events_list` | `GET planner-events/` | 200 Event list |
| `planner_event_create` | `POST planner-events/` with `title, event_date, difficulty_weight, course_id, recurrence_freq, recurrence_count` | 201 Event |
| `planner_event_update` | `PATCH planner-events/{event_id}/` with `is_completed` | 200 Event |
| `note_session_create` | `POST note-sessions/` with `note_id` | 201 Session |
| `note_session_update` | `PATCH note-sessions/{session_id}/` with `summary, ended_at` | 200 Session |
| `calendar_feeds_list` | `GET calendar-feeds/` | 200 Feed list |
| `calendar_feed_create` | `POST calendar-feeds/` with `title, source_kind, raw_ical, course_id` | 201 Feed plus `import_summary` |
| `calendar_feed_update` | `PATCH calendar-feeds/{feed_id}/` with `is_enabled` | 200 Feed |
| `calendar_feed_delete` | `DELETE calendar-feeds/{feed_id}/` | 204 Empty |

An Event has `id, title, event_date, starts_at, ends_at, difficulty_weight, description, course_id, course, is_completed, completed_at, recurrence_freq, recurrence_interval, recurrence_end_date, recurrence_count`. A Session has `id, title, kind, note_id, course_id, summary, starts_at, ends_at`. A Feed has `id, title, source_kind, source_url, is_enabled, course_id, last_sync, date_created, last_edit`. Its import summary has `ok, count, events, error`. Django also supports `GET note-sessions/` and `GET heatmap/`.
