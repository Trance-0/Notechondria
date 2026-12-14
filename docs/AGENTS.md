# docs/AGENTS.md — Notechondria project-specific agent rules

This file extends the canonical rules at the repo root's `AGENTS.md`
(which inherits from the `github.com/Trance-0/AGENTS.md` submodule).
Only project-specific overrides and conventions live here.

## Product and change policy

- Focus the apps on reading, writing, discovering and organizing knowledge.
  Do not reintroduce an Activity dashboard, deadline ranking or passive
  study tracking. Keep existing archives readable.
- Minimize changes and the code readers have to learn. Use one shared
  implementation across apps. Keep source files under 1,000 lines. Split
  by responsibility, preserve documentation, and leave generated build
  outputs out of version control.
- Keep these instructions and `frontend/AGENTS.md` current as behavior changes.
  This project uses the canonical submodule without editing its upstream.
- Only push authorized changes to the existing `main` on origin. Do not
  create or push other remote branches. Protect dirty checkouts. A separate
  local checkout based on current origin/main is appropriate when needed.
- A commit on main is a candidate. Run **all tests on Jenkins**, including
  Django, CLI, shared Flutter, the three apps and browser probes. Check the
  exact commit, results, built versions and deployed behavior. Build/test
  failure blocks promotion. Only a verified stable release may publish
  packages or apps. Never infer release readiness from branch membership.
- The public cloud builder can respond to a main push independently of
  Jenkins. Test the exact local commit in isolated Jenkins first. Set the
  verified status on its release tag, package the native builds and publish
  the approved stable release. Then fast-forward main to that commit and
  verify the webhook. See [release steps](deployment/release.md).
- Keep owner decisions, issue status, release approval and credentials
  separate. Publish an approved stable tag on the Jenkins-verified commit
  only. Use Pages artifacts and GitHub Releases. Never push a Pages branch.
- Use template-first structured import/export. Preview changes, scope GitHub
  bindings to one owner and one course per repo and start with writes off.
  Direct folder-to-GitHub sync and local GitHub credentials are deferred.
  Export only managed files and exclude tokens and calendar subscription URLs.
  Recheck the preview revision on import. Leave a repository path behind
  when a note moves to a different course. Verify the callback against the
  configured API origin. Authorize in the browser before using native apps.

## Host resource budget (IMPORTANT — a violation crashed the dev host)

NEVER RUN TEST CASES OR CONTAINERS THAT THE HOST MAY NOT AFFORD. On
2026-07-10 an agent launched `docker compose up --build -d` (three
parallel Flutter web builds + seven services) on the shared dev host
(3.3 GiB RAM, 2 cores, ~half already used by other stacks) and took
the machine down. Rules, in force for every future round on any host:

1. **Measure before you launch.** Run `free -h` and `nproc`, and list
   running containers, before starting any build, test suite, or
   container. You do not know the host's headroom until you check —
   same discipline as the host-port rule.
2. **Never take more than 70% of the *remaining* RAM.** Budget the
   worst-case footprint of what you are about to start (a Flutter web
   build can spike well past 1.5 GiB; a Django test container needs
   ~300 MiB). If the worst case exceeds 70% of currently-available
   memory, do not run it — split it, cap it, or declare it not
   runnable on this host and say so in the round summary.
3. **Hard-cap everything you start.** Containers get an explicit
   `--memory` limit sized within the budget; builds and test runs are
   wrapped in `timeout` (or an equivalent) so nothing runs unbounded.
4. **Terminate after 5 minutes of silence.** Any process with no
   output for 5 minutes is presumed wedged: kill it, record what
   happened, and fall back — do not wait and do not retry the same
   invocation at the same scale.
5. **Sequential, never parallel, heavy jobs.** One Flutter build or
   one test container at a time. Parallel heavy builds are what
   crashed the host.
6. **Always have a fallback plan** stated before the heavy step: what
   you will do if it OOMs or hangs (smaller target, backend-only
   verification, or explicitly deferring to a bigger machine / CI).
   "Rebuild everything and hope" is not a plan.

## Verification and deployment

- The target is `spark-e004`. Follow `deployment/jenkins/README.md`. The
  Docker controller runs the GitHub main webhook job on its local-docker
  agent. Keep its SCM configuration. A separate isolated Jenkins preflight
  may test an unpublished snapshot without touching persistent app data.
  Do not run test commands on a workstation or in GitHub Actions.
- Publish the three apps and CLI together from an approved stable release
  with a matching VERSION. Keep tests on Jenkins. Build native artifacts on
  the corresponding OS when needed. Do not use production data for tests.
- Never start local containers on hosts with under 16 GiB of RAM. Measure
  available memory even on large hosts. Preserve other running services.
- For product changes bump VERSION, add `docs/versions/<version>.md` and
  its `docs/SUMMARY.md` entry, and append the verification results to
  `docs/LLM_CHECK.md`. Report unrun checks and the specific reason.
- Inspect the webhook run for the pushed SHA and confirm the deployed
  handshake and compiled version of each app whenever deploying. A green
  workflow alone does not prove the app loads.

## §1.7 compliance — canonical module / process names

The canonical `AGENTS.md` §1.7 mandates that every error, warning, info,
and diagnostic message contain three components:

1. **Consequence** — what the user or system can no longer do.
2. **Source module + process** — stable, greppable `Module / process`.
3. **Cause / triggering condition** — the specific trigger.

Informal shape: `"<consequence>: <module>/<process> — <cause>"`.

This project's canonical module / process names are:

| Module (dotted) | Surface | Example processes |
|---|---|---|
| `Editor.Auth` | editor_app auth flows | `restore`, `login`, `oauth.callback`, `logout`, `bind`, `register`, `verify`, `password.reset` |
| `Editor.Sync.Settings` / `Planner.Sync.Settings` / `Portal.Sync.Settings` | per-app settings sync (`core/settings_actions.dart`; `save` includes the API-base handshake check) | `bootstrap`, `save`, `push`, `pull` |
| `Editor.Sync.Courses` | editor category sync | `create`, `update`, `delete`, `reorder`, `push`, `pull` |
| `Editor.Sync.Notes` | editor note sync | `list`, `load`, `save`, `delete`, `pull_public` |
| `Editor.LocalStore` | editor local persistence | `load`, `save`, `clear`, `seed_starter` |
| `Editor.Session` | editor token/profile handling | `restore`, `reject`, `clear` |
| `Editor.UI` | editor user-visible actions | `open_note`, `switch_course`, `feedback`, `render` |
| `Planner.Auth` | planner_app auth flows | same verbs as `Editor.Auth` |
| `Planner.Sync.Events` | planner event/course sync | same verbs |
| `Planner.Sync.Calendar` | planner calendar feeds (`core/calendar.dart`, `core/local_calendar.dart`) | `import`, `parse`, `push`, `pull`, `subscribe`, `refresh`, `toggle`, `delete` |
| `Planner.LocalStore` | planner local persistence | same verbs |
| `Planner.UI` | planner user-visible actions | `open_note`, `switch_course`, `feedback`, `render` |
| `Portal.Auth` | portal_app auth flows | same verbs as `Editor.Auth` |
| `Portal.Sync.FrontPage` | portal front-page sync | `pull` |
| `Portal.LocalStore` | portal local persistence | same verbs |
| `Portal.UI` | portal user-visible actions | same verbs, plus `render` (the shared `StartupErrorWidget`, all apps) |
| `Editor.Startup` / `Planner.Startup` / `Portal.Startup` | cold start and its fallbacks (`core/bootstrap.dart`, `runGuardedApp`) | `bootstrap`, `retry`, `work_offline`, `local_state`, `config`, `handshake`, `session_restore`, `oauth_callback`, `initial_data`, `zone`, `uncaught_error`, `local_folder` |
| `Editor.HTTP` / `Planner.HTTP` / `Portal.HTTP` | per-app HTTP layer (`HttpClientInternalsMixin.send`) | `request`, `response`, `request_failed`, `slow` |
| `Shared.AuthDialog` | `notechondria_shared` auth dialog stack | `login.submit`, `register.submit`, `verify.submit`, `reset.request`, `reset.confirm` |
| `Shared.DebugLog` | shared debug log card / terminal | `ls`, `cd`, `clear`, `copy`, `unknown_command` |
| `Shared.HTTP` | client error fallback | `request` |
| `Shared.Library` | reading history, topics and bookmarks | `load`, `save`, `sync` |
| `Shared.Feedback` | shared copyable feedback (`CopyMessageButton`, `showCopyableSnackBar`) | `copy` |
| `Shared.LocalFolder` | `notechondria_shared` local-folder controller (`src/local_folder/`): qualification, picker, permissions, handle store, scan, lock, change channel | `qualify`, `pick`, `connect`, `permission`, `restore_handle`, `scan`, `rescan`, `observe`, `lock`, `read`, `write`, `journal`, `version_check`, `disconnect` |
| `Shared.LocalFolder.Backend` | in-page `/api/v1` implementation (`LocalFolderTransport`, router, handlers) | `route`, `unsupported`, `notes`, `courses`, `planner`, `calendar.fetch`, `attachments`, `settings`, `search`, `front_page` |
| `Shared.LocalFolder.Archive` | folder and `.nchron` bridge | `import`, `export`, `validate` |
| `Frontend.GithubSync` | cloud GitHub App and account backup | `install`, `repos`, `push` |
| `Backend.Creators.GithubSync` | installation verification and repository guard | `authorize`, `install_callback`, `list_repos`, `commit_and_push` |
| `Jenkins.Release` | verified tag, source and artifact checks | `version`, `verify` |
| `Backend.Creators.Auth` | `backend/creators/api.py` auth endpoints | `register`, `login`, `verify`, `bind`, `oauth.google`, `oauth.github`, `password.reset` |
| `Backend.Creators.Settings` | creators settings endpoints | `get`, `update` |
| `Backend.Notes.Courses` | `backend/notes/api.py` course endpoints | `list`, `create`, `update`, `delete`, `reorder` |
| `Backend.Notes.Notes` | notes endpoints | `list`, `create`, `update`, `delete`, `restore`, `empty_trash` |
| `Backend.Notes.Import` | import/export endpoints | `parse`, `validate` |
| `Backend.Mcp.Protocol` | `backend/mcp/` MCP protocol plumbing | `handshake`, `tool_call`, `tool_list` |
| `Backend.Gptutils` | OpenAI/vendor client wrappers | `complete`, `embed`, `parse` |

Component-assembly convention:

- Dart host apps write structured entries with the shared `DebugLogEntry`
  — `source` field = the table row above, `message` field = the
  `<consequence> — <cause>` pair.
- User-facing SnackBars / dialogs / `ActionFeedback.message` strings
  follow the full `"<consequence>: <module>/<process> — <cause>"` shape
  so the operator can paste the string back into logs verbatim.
- Backend exception messages and `Response({"detail": ...})` payloads
  follow the same full shape. Tests that historically matched narrow
  substrings (e.g. `"bind"` in account-binding rejection detail) keep
  those substrings **intact** — rewording appends context without
  dropping the sentinel.

Preserved parser sentinels (verbatim substrings that must survive any
rewrite, documented here so future agents don't strip them):

- `invalid token` / `authentication credentials were not provided` /
  `token_not_valid` / `session rejected:` — the session-rejection
  detectors in each app's `core/initial_data.dart` (two hits in one load
  clear the session). `shapedErrorMessage` prefixes `session rejected:`
  onto every 401 body without an em-dash. No local-folder message may
  contain any of the four (design `docs/development/local_folder_mode.md`
  2.5; checked by `test/local_folder/messages_test.dart`).
- `not_registered` / `No account found` — OAuth registration prompt.
- `bind` — backend account-binding tests in
  `backend/creators/tests.py::test_*_bind*`.

## Bark push notifications after commit / before push

If there is any `*.bark.env` file in the project root, treat its
contents as Bark push URLs (one URL per file, possibly multiple
files). After all tests pass and you are ready to push, send a
short progress summary to every Bark URL by POSTing JSON to the
URL without the trailing `/$0` segment:

```bash
curl -sS -X POST <URL_WITHOUT_/$0> \
  -H 'Content-Type: application/json' \
  -d '{"title":"Notechondria 0.1.XX ready to push","body":"<short summary>"}'
```

`*.bark.env` files are covered by `*.env` in `.gitignore` — never
commit them, never echo their contents to logs or commit messages,
and never include them in any PR body. The URL contains a
device-specific secret.

See <https://bark.day.app/> for the Bark API reference. Keep
notifications short (1 line body) so they render on the iOS lock
screen without truncation.

## Persistent storage contract (owner, 2026-11-03)

Assume Jenkins and Notechondria Docker stacks, containers, and Docker volume
metadata may be destroyed. Keep authoritative data on the host under
`/home/motuariki/Documents/DockerVolumes/<stack>/<volume-folder>`, following
the existing stack-directory/volume-subdirectory convention. Named volumes
must bind to those host folders; Docker-managed or anonymous volumes are not
sufficient for durable state. Never store secrets, backup archives, app data,
Jenkins jobs/history, or required agent settings only in writable layers or
checkouts. Build caches are disposable. Preserve old data and verify copies
before repointing mounts. Backup archives follow
`backups/<stack>_<volume>_<timestamp>.zip`. Recreating a stack must reuse its
host data and private credentials without reinitialization or token rotation.
