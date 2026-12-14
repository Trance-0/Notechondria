# Model Context Protocol server

The [backend](backend.md) exposes `/mcp/` for authenticated tools. The
[standalone CLI](../../cli/README.md) provides the same tool names over
stdio and calls the REST API. Install `notechondria_mcp-0.1.204-py3-none-any.whl`
from the [v0.1.204 GitHub release](https://github.com/Trance-0/Notechondria/releases/tag/v0.1.204)
with `python -m pip install --no-index --upgrade ./notechondria_mcp-0.1.204-py3-none-any.whl`.

Keep tool schemas and behavior aligned in `backend/mcp/` and
`cli/notechondria_mcp/tools.py`. See the
[CLI migration guide](../integrations/mcp-cli-migration.md).

## Mounting

`backend/notechondria/urls.py` includes
`path('mcp/', include('mcp.urls'))`. The MCP endpoint is at
`/mcp/` (no `/api/v1/` prefix, by design — MCP is a separate
protocol surface).

**Reverse-proxy note (bug fixed in 0.1.160):** any gateway in front
of the backend must route `/mcp/` explicitly. The Docker full-stack
gateway (`deployment/docker/nginx/default.conf`) only proxied
`/api/` + `/admin/`, so `/mcp/` returned the gateway's 404 and the
MCP server was unreachable on that deployment path even though the
backend served it. Mirror the `/mcp/` location block when
configuring any other reverse proxy (Cloudflare, 1Panel, etc.).

## Server instructions (`initialize`)

Both servers return an `instructions` string in the `initialize`
result: the baseline operating manual in
`backend/mcp/instructions.py` (data model, workflows, batch
guidance), with the user's per-account `skill.md`
(`Creator.mcp_skill_md`) appended under a `## User skill.md` heading
when present. Parity rule: `cli/notechondria_mcp/instructions.py`
keeps the identical `BASE_INSTRUCTIONS` text.

## Agent test identity

`python manage.py seed_agent_user` (guarded: `DEBUG=True` or
`ALLOW_AGENT_SEED=1`) idempotently creates the `agent-tester` user
and prints a fresh `ntc_` key — the non-interactive path agents use
against a local stack. See
[`../testing/agent_remote_testing.md`](../testing/agent_remote_testing.md).

## Authentication

`ApiKeyAuthentication` from
[`creators/authentication.py`](creators.md#authentication). The key
prefix is `ntc_` and the scheme keyword is `Bearer`:

```http
Authorization: Bearer ntc_<secret>
```

Calls without a valid API key return `401`. The same
`ApiKeyAuthentication` is in `DEFAULT_AUTHENTICATION_CLASSES`, so an
`ntc_` key authenticates every `/api/v1/` endpoint too — the CLI uses
exactly this to talk to the REST API.

Settings calls `POST /api/v1/auth/rotate-api-key/`. Save the `api_key`
from this response immediately. Only `api_key_prefix` is visible later.
Use `/mcp/` on the selected backend as the endpoint. See
[API key rotation](creators.md#api-keys).

## Tools (`mcp/tools.py`)

The backend registers tools from `tools.py`, `course_tools.py` and
`planner_tools.py`. Use `tools/list` to inspect current schemas.
A failed tool call returns `isError` in the MCP result.

- **Profile / account**: `get_profile`, `update_profile`.
- **Notes**: `list_notes`, `get_note`, `get_note_by_uuid`,
  `create_note`, `update_note`, `delete_note`, `search_notes`.
- **Note versions**: `list_note_versions`, `snapshot_note`,
  `restore_note_version`.
- **Attachments**: `list_attachments`, `delete_attachment`.
- **Recycle bin**: `list_deleted_notes`, `restore_deleted_note`,
  `empty_recycle_bin`.
- **Courses**: `list_courses`, `get_course`, `create_course`,
  `update_course`, `delete_course`, `get_course_git`, `set_course_git`,
  `import_course_git`, `sync_course_git`, `list_course_notes`, `reorder_courses`,
  `subscribe_course`, `unsubscribe_course`.
- **GitHub App** tools include `github_app_status`, `connect_github_app`
  and `list_github_repos`. See [course repositories](#course-repositories).
- **Activity / heatmap**: `get_heatmap`, `get_recent_activity`,
  `get_activity`, `get_activity_week`.
- **Note sessions**: `list_note_sessions`, `create_note_session`,
  `end_note_session`.
- **Planner events**: `list_events`, `create_event`, `update_event`,
  `delete_event`.
- **Calendar feeds**: `list_calendar_feeds`, `create_calendar_feed`,
  `update_calendar_feed`, `delete_calendar_feed`.

## Course repositories

`create_course` accepts `from_template` and `template_locale` (`en` or `zh`)
for a local starter. The course title and description are public.
Course listings expose private note titles only to the owner. Review the
[course format and sharing rules](../integrations/course-repo-format.md)
before choosing what to import.

1. In Settings, authorize the GitHub App. Check `github_app_status` and
   `list_github_repos`. The `connect_github_app` tool accepts only the
   verified `installation_id` for this account and an optional
   `repo_full_name` for [account backups](../integrations/github-sync.md).
   GitHub supplies the account identity and default branch.
2. Select a separate course repository with `set_course_git`. Use
   `get_course_git` to inspect the binding.
3. Call `import_course_git` with `course_id` to preview. Review the sections,
   counts and warnings. Repeat with `course_id` and the returned `revision`
   to apply. A missing revision on REST POST or a stale revision aborts the
   import. Preview again after changes.
4. To permit writes, explicitly set `sync_enabled` to `true`. This allows
   immediate `sync_course_git` and automatic writes after the configured
   idle period. Writes are limited to mapped documents allowed by `sync.write`.

## REST coverage

The CLI uses the following routes on the selected backend.

| Tool(s) | `/api/v1/` endpoint |
| --- | --- |
| `get_profile` / `update_profile` | `GET` / `PATCH` `settings/` |
| `list_notes` / `create_note` | `GET` / `POST` `notes/` |
| `get_note` / `update_note` / `delete_note` | `GET` / `PATCH` / `DELETE` `notes/<id>/` |
| `search_notes` | `GET notes/?q=&scope=` |
| `get_note_by_uuid` | `GET notes/uuid/<uuid>/` |
| `list_note_versions` | `GET notes/<id>/history/` |
| `snapshot_note` | `POST notes/<id>/snapshot/` |
| `restore_note_version` | `POST notes/<id>/restore/<version_id>/` |
| `list_attachments` / `delete_attachment` | `notes/<id>/attachments/[<aid>/]` |
| `list_deleted_notes` | `GET notes/deleted/` |
| `restore_deleted_note` | `POST notes/<id>/restore/` |
| `empty_recycle_bin` | `notes/deleted/empty/` |
| courses CRUD | `courses/[<id>/]` |
| `get_course_git` / `set_course_git` | `GET` / `PUT` / `DELETE` `courses/<id>/git/` |
| `import_course_git` | `GET / POST courses/<id>/git/import/` |
| `sync_course_git` | `POST courses/<id>/git/sync/` |
| `list_course_notes` | `GET courses/<id>/notes/` |
| `reorder_courses` | `POST courses/reorder/` |
| `subscribe_course` / `unsubscribe_course` | `POST` / `DELETE` `courses/<id>/subscribe/` |
| `github_app_status` | `GET integrations/github/status/` |
| `connect_github_app` | `POST integrations/github/callback/` |
| `list_github_repos` | `GET integrations/github/repos/` |
| `get_heatmap` | `GET heatmap/` |
| `get_recent_activity` / `get_activity` | `GET activity/` |
| `get_activity_week` | `GET activity/week/` |
| `list_note_sessions` | `GET note-sessions/?note_id=&limit=` |
| `create_note_session` / `end_note_session` | `POST` / `PATCH` `note-sessions/[<id>/]` |
| planner events | `planner-events/[<id>/]` |
| calendar feeds | `calendar-feeds/[<id>/]` |

## Tests

[Jenkins](backend.md#tests) runs the MCP and CLI regression suites.
They cover authentication, tool discovery, private note visibility,
template creation, preview and confirmation, and write permissions.
