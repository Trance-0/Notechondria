# Casdoor migration status

**Phases 1–3 are complete.** Casdoor is the primary cloud sign-in provider for the editor, planner and portal. The existing-account password login is a permanent fallback during outages. The [setup guide](casdoor-setup.md) records the web redirect URLs, organization, token fields and backend environment.

## What shipped

| Phase | Implementation |
| --- | --- |
| 1. Survey | [0.1.95](../versions/0.1.95.md) recorded the original account, identity and session dependencies. |
| 2. Backend | [0.1.96](../versions/0.1.96.md) added JWT authentication, `Creator.casdoor_sub`, public configuration and code exchange. |
| 3. Frontend | The [shared OAuth flow](../versions/0.1.97.md) and [cutover](../versions/0.1.101.md) moved sign-in to Casdoor. All three web apps return to their own URLs. |
| 4. Legacy routes | Registration, email verification and password recovery moved to Casdoor. The [0.1.127 decision](../versions/0.1.127.md) retains `POST /api/v1/auth/login/` for existing users. |
| 5. Cleanup | Creator migration `0031` removed the invitation, verification and per-device session models in [0.1.106](../versions/0.1.106.md). Migration `0033` removed `SocialAccount` with the [profile refresh](../versions/0.1.119.md). |

The cleanup removed the unused direct Google callback, legacy HTML account forms, views, templates and the old verification email template. The [GitHub App callback](github-sync.md#backend-configuration) serves installation authorization. It is independent of social sign-in through Casdoor.

## Identity and ownership

`Creator.user_id` still links each profile to a Django user. `Creator.casdoor_sub` identifies the linked Casdoor account. Courses, notes, attachments, bookmarks, settings and GitHub integration remain in Notechondria.

A verified identity resolves by its stored subject. A matching email alone does not link two accounts. The [account choice introduced in 0.1.118](../versions/0.1.118.md) lets the user prove ownership of an existing account or create one with a chosen password.

| Request under `/api/v1/auth/casdoor/` | Result |
| --- | --- |
| `GET config/` | Public client settings and organization login URL, or `{"configured":false}` |
| `POST exchange/` with `code` and optional `state` | An authenticated profile and access token for an existing link, or a ten-minute `link_challenge` with identity details |
| `POST link/bind/` with `nonce`, `username` or `email`, and `password` | Links the challenge to an existing account after checking credentials |
| `POST link/create/` with `nonce` and `password` | Creates a local account using the verified identity from the challenge |
| Authenticated `POST bind/` with `code` | Links Casdoor to the currently signed-in local account |
| Authenticated `DELETE unlink/` | Removes the current account's Casdoor association |

Use the returned `link_challenge` value as `nonce`. A duplicate identity can return 409. Review which account to link before proceeding. Profile refresh updates display name, avatar URL, email and names while preserving the local username.

## Sessions and fallback

- The apps send a Casdoor JWT as `Authorization: Bearer <jwt>`. `CasdoorJWTAuthentication` verifies it on authenticated requests. Casdoor manages its external sessions.
- `GET /api/v1/auth/session/` returns the current user without minting a new token. `POST /api/v1/auth/logout/` returns 204 and clears a Django session if present. Clients discard the token. These compatibility endpoints do not recreate the former per-device session table or revoke another device's shared token.
- Password fallback first checks the existing local hash. If it fails for a linked active user, the backend can verify the submitted credentials with Casdoor. Only a matching verified subject permits the hash to be refreshed. During an outage, only the last stored local hash can authenticate the user. Success returns a DRF token for `Authorization: Token <token>`.
- MCP API keys remain independent. `POST /api/v1/auth/rotate-api-key/` rotates the key. GitHub repository permissions use the [separate GitHub App](github-sync.md).

The [API specification](../api/backend_api_spec.md) distinguishes Django responses from folder-mode session fixtures. Local folders require no cloud identity.
