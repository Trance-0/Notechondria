# Accounts and settings

`backend/creators/` manages the profile and settings for a Django user.
`creators.utils.ensure_creator(user)` returns the associated `Creator`.
See the [API reference](../api/backend_api_spec.md) for request shapes.

## Authentication

Casdoor handles registration, email verification, password recovery and social
sign-in. The apps fetch `GET /api/v1/auth/casdoor/config/`, open the sign-in
page and exchange the returned code at `POST /api/v1/auth/casdoor/exchange/`.
A verified subject identifies an account through `Creator.casdoor_sub`.

An unknown subject triggers a one-time `LinkChallenge`. The user can bind
an existing account by proving its password or create a new account. Matching
email addresses alone never authorize a binding. For rollout and configuration
see [Casdoor setup](../integrations/casdoor-setup.md) and
[account migration](../integrations/casdoor-migration.md).

**Password login remains available** for existing active accounts, including
when Casdoor is unavailable. `POST /api/v1/auth/login/` accepts `password`
and one of `email`, `identifier` or `username`. The server looks up email first,
then username, and checks the local password. If that fails for a linked
account, a successful Casdoor password grant with the same verified subject
can refresh the local hash. Login returns the user's shared DRF token.

The default REST authentication classes run in this order.

| Credential | Handler |
| --- | --- |
| `Bearer ntc_<secret>` | `ApiKeyAuthentication` |
| `Bearer <JWT>` or `Token <JWT>` | `CasdoorJWTAuthentication` |
| `Token <DRF key>` | `TokenAuthentication` |

## Sessions

On startup, apps check a saved credential with `GET /api/v1/auth/session/`.
A successful response includes `authenticated` and `user`, without returning
a fresh token. Authenticated `POST /api/v1/auth/logout/` clears any Django
cookie session and returns 204. The app discards its saved credential.
The shared DRF key remains valid on other devices. Manage external sessions
in Casdoor.

## Settings

Use `GET /api/v1/settings/` to load the profile and `PATCH` to change selected
fields. Send JSON for preferences or multipart data for avatar uploads.
The apps check a new API base URL with the [handshake](backend.md#handshake).
`app_settings_updated_at` tracks preference updates, and `last_seen_versions`
merges changes by app. `uncategorized_folder_name` controls the Inbox label.

## API keys

`POST /api/v1/auth/rotate-api-key/` returns `api_key` once and invalidates
the previous key. The backend stores a SHA-256 hash and `api_key_prefix`.
Use the new key with the [MCP server](mcp.md) at `/mcp/` or with REST.

## GitHub App

Repository access requires a verified GitHub App installation. The
`/auth/github/callback` page hands the installation result back to the app.
The signed-in user completes verification at
`POST /api/v1/integrations/github/callback/`. The `status/` endpoint reports
verified connections and accepts `DELETE` to disconnect. Accounts with
unverified installation IDs need to reconnect.

Use separate repositories for [account backups](../integrations/github-sync.md)
and [course content](../integrations/course-repo-format.md).
