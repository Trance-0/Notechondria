# Backend (`backend/`)

Django REST Framework serves the [editor](../client/editor_app.md),
[planner](../client/planner_app.md) and [portal](../client/portal_app.md).
See the [API reference](../api/backend_api_spec.md) for endpoint details.

## Runtime shape

The production container runs Python 3.11, Django 4.2, Gunicorn and PostgreSQL.
`backend/notechondria/settings.py` configures the application and middleware.
`backend/notechondria/urls.py` mounts the project routes, and `api_urls.py`
defines the `/api/v1/` API.

## Django apps

| App | Responsibility |
| --- | --- |
| `creators` | [Accounts, sessions, API keys and settings](creators.md) |
| `notes` | [Documents, history, attachments and the recycle bin](notes.md) |
| `courses` | [Course packages and repository imports](../integrations/course-repo-format.md) |
| `planner` | Calendar and planner data |
| `mcp` | [Model Context Protocol server](mcp.md) |
| `gptutils` | [Inactive AI integration](#gptutils-app-stubbed) |

## URL topology

| Route | Purpose |
| --- | --- |
| `/` | Liveness probe |
| `/handshake/` and `/api/v1/handshake/` | [Client compatibility](#handshake) |
| `/api/v1/` | Application API, including [sign-in and session checks](creators.md#authentication) |
| `/mcp/` | MCP server |
| `/auth/github/callback` | GitHub App installation handoff |
| `/admin/` | Django admin |
| `/media/` | Uploaded files |

## Notes API

`notes/api_courses.py` serves `GET /api/v1/front-page/` through
`FrontPageApiView`. See [Notes](notes.md) for supporting models and APIs.

## Notes services

`notes/services.py` contains shared helpers including `normalize_calendar_url`
for calendar feeds and `seed_welcome_note` for first use.

## `gptutils` app (stubbed)

`gpt_request_parser.py` raises `NotImplementedError`. The models and
migrations remain for compatibility. See [AI integration](../development/ai_integration.md).

## Handshake

Before saving an API base URL, clients request `GET /api/v1/handshake/`
and check for service `notechondria-backend` and API version `v1`.
The response includes `version`, `min_frontend_version`, `capabilities`,
`build` and `storage`. Set `MIN_FRONTEND_VERSION` to require a newer
client. An empty value leaves the minimum version unset.

## Request timing middleware

`RequestTimingMiddleware` runs first and writes status, elapsed milliseconds,
method and path to `notechondria.access`. Query strings are omitted to protect
callback credentials. A 5xx response logs at error level. Other responses
log at info level. Duration highlighting changes at 500 ms and 2000 ms.
Set `DJANGO_ACCESS_LOG_FORCE_COLOR=1` to enable color outside a terminal.

## API CORS middleware

`ApiCorsMiddleware` handles `OPTIONS` on `/api/*` and `/media/*` with 204.
It adds CORS headers when the origin host is `localhost`, `127.0.0.1`, an
entry in `ALLOWED_HOSTS` or a host from `CSRF_TRUSTED_ORIGINS`.

## Entrypoint (`backend/entrypoint.sh`)

1. Wait up to 300 seconds for PostgreSQL and check credentials.
2. Normalize static and media paths.
3. Check for pending migrations, apply them and run `bootstrap_platform`.
4. Collect static files and verify the admin and DRF assets.
5. Run the supplied command or start Gunicorn with the Django WSGI application.

## Deploy paths

See the [deployment overview](../deployment/overview.md) for hosting options
and the [project guide](../AGENTS.md) for stable release requirements.

## Tests

Jenkins runs `deployment/jenkins/scripts/test_backend.sh` with
`notechondria.settings_test` for migration checks and Django tests. It uses
an in-memory SQLite database and temporary media. See the
[backend test plan](../testing/backend_test_plan.md).
