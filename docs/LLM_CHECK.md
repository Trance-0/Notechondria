# LLM_CHECK

Use this checklist at the end of each modification round.

## Common mistakes seen in prior rounds

1. Claiming UI capture work without a runnable Flutter toolchain.
2. Adding docs or scripts without checking that file paths still match the current repo layout.
3. Writing pipeline and shell scripts whose argument order does not actually line up.
4. Leaving visible text encoding artifacts in UI copy.
5. Reporting success without clearly separating verified work from unverified work.
6. Expanding scope without checking whether there were already user changes in the worktree.
7. Assuming a host port such as `80`, `443`, `8080`, or any other port is free without first confirming it on the target machine; you do not know the host machine state, so never assign host ports on assumption.
8. Launching builds/tests/containers beyond what the host can afford (crashed the 3.3 GiB dev host on 2026-07-10 with three parallel Flutter Docker builds + a 7-service stack). Check `free -h` first; take at most 70% of remaining RAM; `--memory`-cap containers; `timeout`-wrap runs; kill anything silent for 5 minutes; run heavy jobs sequentially. See docs/AGENTS.md "Host resource budget".
9. Post-processing generated web output with whole-file regexes. 0.1.196's Pages service-worker strip also matched the inlined `flutter.js` loader's own `serviceWorkerSettings:e` parameter, so every app threw `ReferenceError: e is not defined` and stayed blank for two releases while CI was green (VM smoke tests never run the bootstrap JS). Scope edits of `flutter_bootstrap.js` to the call site after `//# sourceMappingURL=flutter.js.map`, assert the loader is unchanged, and load the built bundle in a real browser before claiming a web fix.
10. Building a frontend without `APP_VERSION`. The apps compile `String.fromEnvironment('APP_VERSION', defaultValue: '0.1.21')`, so a Docker or Jenkins build that omits it ships 0.1.21 and the shared version banner shows a false "A new version is available. Refresh to update. (v0.1.21 → v0.1.NNN)" that a refresh never clears (seen on the 0.1.198 local preview). Pass `--dart-define=APP_VERSION` (Pages) or `--build-arg APP_VERSION` (Docker) from `VERSION`, then grep the built `main.dart.js` for the dominant `"0.1.NNN"`.
11. Showing an error in a SnackBar while a dialog is open, or relying on a page-body `SelectionArea` to make messages copyable. The SnackBar is painted under the dialog's modal barrier (0.1.198 planner "Import failed: ... no cloud session" could be neither read in full nor copied), and `SelectionArea` covers neither SnackBars (ScaffoldMessenger) nor dialogs (separate routes). Show dialog errors inline with the shared `FeedbackText`, raise SnackBars through `showCopyableSnackBar` / `showMessage`, and give standalone messages a `CopyMessageButton`.
12. Sending a request outside `HttpClientInternalsMixin.send`. The 0.1.198 `verifyHandshake` called `_httpClient.get` directly, so the first contact with the backend was never logged and ignored the startup budget, and the startup log could not say whether the backend was reachable. Route every request through `send` (startup steps through `startupStep`), and log causes with `describeRequestFailure`, not `error.runtimeType` (release web builds print `minified:Au`).
13. Opening a persistence gate late in a load. The first 0.1.199 draft set `_localLogsLoaded` only after the log merge near the end of `_loadLocalState`, so a start that threw earlier (a corrupt cached value) dropped every log write for the session, Retry included: the one case where a stored startup log matters most. Merge the stored history right after the store load, and open the gate in the failure handler too.
14. Reusing a cause fragment as a whole user-facing message. `HandshakeResult.error` is written as a cause, and Settings showed it as `Backend handshake failed for <url>: <cause>` with no `Module/process`. When a string written as a fragment reaches the UI, wrap it in the full `<consequence>: <Module>/<process> — <cause>` shape at that call site.

## Round-end checklist

- Confirm every command or test reported as passed was actually run in the current environment.
- Confirm every command or test not run is called out explicitly with the reason.
- Confirm docs reference current paths such as `backend/`, `frontend/`, `docs/`, and `deployment/`.
- Confirm `CODEX.md` was updated when the round materially changed architecture, product scope, or the prompt recipe needed to recreate the project.
- Confirm CI files and scripts agree on invocation syntax and environment variable names.
- Confirm UI strings are plain, intentional, and free of mojibake or placeholder artifacts.
- Confirm `.gitignore` ignores local junk without hiding required tracked source files.
- Confirm no unrelated user changes were reverted.
- Confirm every host port assignment was explicitly verified for the target machine instead of assuming a common port is available; you have no knowledge of host port availability until it is checked.

## Current round log

- 2026-10-20 (docs only, no VERSION bump; stays 0.1.202): local folder
  mode handoff for a new session on a new machine. Added
  `docs/development/local_folder_mode/next_phase.md` (state, resume steps,
  baselines, hardening round then Phase 4 sub-steps then Phase 5, working
  method, open owner decisions) with its SUMMARY entry, and a "Next
  session" block in `docs/TODO.md`. Paths and line counts checked against
  the tree at `5efd96ff`; `scripts/local_folder_verify/` is written by a
  parallel agent this round. NOT RUN: tests and builds (no code change).

- 0.1.202 (2026-10-20): RELEASE, owner request (local folder storage
  mode), Phase 3 of `docs/development/local_folder_mode.md` 9.1. The
  planner and portal SHOW "Use a local folder (no account)" (desktop
  Chromium); all three apps now offer it. Code commits (earlier in the
  round, not pushed): 336f24e4 and fa6d92ab shared planner events, week
  view, calendar feeds; 95b0e013 and 9bbf1a77 planner wiring, option,
  smoke checks; 44a3ed8a and ced339a4 portal wiring, option, smoke check;
  835ceeb2 and 345b7fdd TODO "Deferred from Phase 3". This commit:
  VERSION, `docs/versions/0.1.202.md` + SUMMARY entry, TODO (Phase 3
  ticked; this round's browser findings added), README, `docs/readme.md`,
  `docs/client/planner_app.md`, `docs/client/portal_app.md`,
  `docs/development/storage_model.md`, and the stale "No app shows the
  option" line in `frontend/AGENTS.md`. No code change in the release
  step (no check failed). VERIFIED (Flutter 3.44.0
  `ghcr.io/cirruslabs/flutter:stable`, one container at a time under
  `flock`, `timeout`; `--memory 6g` discarded by this kernel; scratch =
  `git archive 345b7fdd frontend`; logs in `/tmp/nc_verify/rel202_*`):
  editor analyze 99 issues, 0 errors (unchanged); smoke editor 15,
  planner 22, portal 23; release web builds of all three with
  `--base-href /Notechondria/<app>/ --no-web-resources-cdn` and
  `APP_VERSION=0.1.202` OK, each bundle's dominant version `0.1.202`;
  `test/local_folder/ -r compact` without `pub get` 353 passed; no OPFS
  test-hook string in any release bundle (planner and portal hook builds
  are byte-identical, Q13). Headless Chromium 131
  (`nc-lf1a-flutter-chromium:local`, `--network none`, no `-p`, listeners
  127.0.0.1:8099 and :9222 only, picker stubbed to OPFS): planner connect,
  event create, complete, `.ics` import, reload (event still checked,
  lecture listed, folder files checked each step), `/api/` 6 in the
  signed-out boot and 0 after connect; portal connect, event, note with
  title, reload, cold `#/note/<uuid>` (title by screenshot; viewer text
  is not in the semantics tree), `/api/` 5 in the boot and 0 after
  connect. Firefox 132 (planner release build, BiDi on 127.0.0.1):
  option `aria-disabled="true"` with the noDirectoryPicker message.
  Loopback preview rebuilt (`scripts/local_remote_deploy.sh up` under
  `flock`): `/api/v1/front-page/` 200 JSON, each `main.dart.js` reports
  `0.1.202`, only the gateway publishes, on 127.0.0.1:9068. Earlier in
  Phase 3: backend contract 42 fixtures OK; planner analyze 105 / portal
  123, 0 errors. NOT RUN: manual desktop-Chrome checks with a real disk
  folder (8.6) in any app, the Firefox check of the portal, subscribe by
  URL in folder mode against a real calendar host, shared full suite
  (only `test/local_folder/` this round), CI (not pushed). FOUND,
  deferred to TODO: portal note viewer text missing from the
  accessibility tree; "local-folder" shown as the author; a new folder
  note missing from the portal list until a reload; offline font
  fallback retries (1,866 `fonts.gstatic.com` requests in one planner
  run); planner "Start empty" moves the starter data in.

- 0.1.201 (2026-10-20): RELEASE, owner request (local folder storage
  mode), Phase 2 of `docs/development/local_folder_mode.md` 9.1. The
  editor SHOWS "Use a local folder (no account)" (desktop Chromium);
  planner and portal still hidden (Phase 3). Code commits (earlier in
  the round, not pushed): 66781a5d folder-aware image provider, 92364f5d
  content routes, ce17e61b editor wiring, ada0555c option strings and
  widgets, bf345d6c show the option (plus loop 2a 3b28d0bb, cf441968).
  This commit: VERSION, `docs/versions/0.1.201.md` + SUMMARY entry,
  TODO (Phase 2 ticked; review-2a-pass2 L2A2-1 to L2A2-5 and this
  round's browser findings deferred), README, `docs/readme.md`,
  `docs/client/editor_app.md`, `docs/development/storage_model.md`.
  VERIFIED (Flutter 3.44.0 `ghcr.io/cirruslabs/flutter:stable`, one
  container at a time under `flock`, `timeout`; `--memory` discarded by
  this kernel; scratch = `git archive bf345d6c frontend`; logs in
  `/tmp/nc_verify/rel201_*`): planner analyze 105 / portal 123 issues,
  0 errors (unchanged from 0.1.200); smoke planner 14 (the 0.1.200 "15"
  was all of `test/`, smoke file has 14 in both), portal 15, editor 15;
  release web builds of all three with `APP_VERSION=0.1.201` OK, each
  bundle's dominant version `0.1.201`; `test/local_folder/ -r compact`
  without `pub get` 306 passed; no OPFS test-hook string in any release
  bundle (the hook build has none either: the hook is unreachable from
  app code, so the grep cannot fail today, TODO Q13). Headless Chromium
  131 (`nc-lf1a-flutter-chromium:local`, `--network none`, no `-p`,
  listeners 127.0.0.1:8099 and :9222 only): connect, create, edit,
  delete, restore, second note deleted, empty recycle bin, reload; folder
  files checked after each step; `/api/` requests 4 during the signed-out
  boot, 0 after the folder was chosen and 0 on the reload boot. The
  picker was stubbed to return an OPFS directory (headless answers
  AbortError, U3). Firefox 132 (Playwright build, WebDriver BiDi on
  127.0.0.1): option `aria-disabled="true"` with the noDirectoryPicker
  message. Loopback preview rebuilt (`scripts/local_remote_deploy.sh up`;
  only 127.0.0.1:9068 published). Earlier in Phase 2: shared all 395
  pass / 3 fail (pre-existing banner trio), editor analyze 99 / 0
  errors, editor `test/` 29, backend contract OK. NOT RUN: manual
  desktop-Chrome checks with a real disk folder (8.6), U1/U5/U7/U10/U17/
  U18, Chromium OPFS suite after Phase 2 (no web-only file in Phase 2
  but `writeBytes` over OPFS is untested), CI (not pushed). FOUND,
  deferred to TODO: Roboto and Noto fallback fonts load from
  `fonts.gstatic.com` (offline first load draws no text; screenshots of
  the `--network none` run show no glyphs, the semantics label dumps are
  the readable evidence); folder-mode labels "Synced to cloud", "Online.
  API URL", "Cloud recycle bin".

- 0.1.200 (2026-10-19): FEATURE, owner request (local folder storage
  mode), Phase 1 foundation of `docs/development/local_folder_mode.md`
  9.1. Option HIDDEN in every app; no app reads the storage key yet.
  NEW (shared `lib/src/`): `local_folder/transport.dart`,
  `storage_mode_client.dart`, `router.dart`, `handlers/{records,
  auth_settings,courses,notes,trash}.dart`,
  `components/local_folder_{sign_in_option,status_card,reconnect_view}.dart`;
  21 fixtures in `test/fixtures/api_v1/`; `backend/notes/test_api_contract.py`
  (Q14). CHANGED: `AuthHub.localFolderOption` slot; `runGuardedApp(prepare:)`;
  startup budget skipped for requests a `LocalRoutingClient` answers in the
  page; `pingBackend(client:)`; session mixin `localFolder` getter (each
  shell returns null, T7(c)), `disconnectFolder()`, `logout()` guard,
  folder session messages, `cloudOnly`/`cloudOnlyAction` (inert gates on
  the GitHub card builder and the template restore, T7(f)); multipart
  `_httpClient.send(request)` at 8 sites; `scrubSessionSentinels` folds per
  character (phase 1a review LOW, U+212A); `backend-tests.yml` paths and
  `contract-responses` artifact. Deviations recorded in design 12.4.
  VERIFIED (Docker `ghcr.io/cirruslabs/flutter:stable`, Flutter 3.44.0, one
  container at a time, `timeout`; `--memory` discarded by this kernel):
  shared analyze 7 issues (all pre-existing, unchanged), shared tests 306
  pass / 3 fail (the pre-existing `version_update_banner_test.dart` ones;
  baseline 241 / 3), `test/local_folder/` 217 pass; editor smoke 8 pass
  (baseline 5), planner 15 pass, portal smoke 15 pass; app analyze 99 /
  105 / 123 issues, 0 errors (unchanged); web release builds of all three
  apps OK (bundle reports 0.1.200); `notes.test_api_contract` OK in
  `python:3.11-slim` (it first caught `app_settings` carrying the
  per-device keys, fixed in the fixtures). No listener started; the folder
  tests assert zero requests reach the recorder. NOT RUN: Chromium OPFS
  test, full backend suite, manual Chrome checks (8.6, in `docs/TODO.md`),
  CI (not pushed).

- 0.1.199 follow-up (2026-10-17, no VERSION bump): Phase 1 review
  finding 1. ROOT CAUSE: `planner_app/lib/core/calendar.dart:154-172`
  `_subscribeCalendarFeed` wrapped `createCalendarFeed` and
  `_refreshCalendarState` in one `try`, so a refresh failure after a
  successful create returned `Calendar not subscribed:
  Planner.Sync.Calendar/subscribe — <cause>.` and kept the dialog open; a
  retry registered a duplicate server-side feed. FIX: the refresh failure
  is handled on its own, as in `_importCalendarFeed` (WARNING `Calendar
  list not refreshed: Planner.Sync.Calendar/refresh — <cause>; the
  subscription itself succeeded.`), and the success result is returned.
  New planner `smoke_test.dart` case (create OK, feed-list GET refused):
  one create call, dialog closed; it failed on the unfixed code. VERIFIED
  (Docker `ghcr.io/cirruslabs/flutter:stable`, Flutter 3.44.0, one
  container, `--memory 4g` (discarded by this kernel) + `timeout`):
  planner analyze 0 errors (105 issues, unchanged apart from line
  shifts); planner tests 15 pass (was 14). NOT RUN: editor, portal, and
  shared suites (untouched), web builds, CI.

- 0.1.199 (2026-10-16): FIX, owner-reported. (1) Planner "Import failed ...
  no cloud session, sign in first", and the warning could not be copied.
  (2) No useful startup log, and two loading screens. ROOT CAUSES (0.1.198
  line numbers): `planner_app/lib/core/calendar.dart:27-37`
  `_importCalendarFeed` required a token and only POSTed to the backend;
  `planner_app/lib/modules/activity_calendar.dart:685-693` showed
  `Import failed: $error` in a SnackBar under the dialog's modal barrier;
  the page-body `SelectionArea` covers neither SnackBars nor dialogs. Each
  `<app>_app/web/index.html:51-56,79` drew a CSS spinner, then the Flutter
  splash (different layout) faded in; `if (_isLoading)
  LinearProgressIndicator` was built under the splash (planner
  `lib/app_shell.dart:665`, editor `lib/core/build_helpers.dart:477`,
  portal `lib/app_shell.dart:823`) and the 10s splash timer
  (`lib/core/bootstrap.dart:18`, portal `:17`) could expire before the
  budget; `verifyHandshake` bypassed `HttpClientInternalsMixin.send`
  (planner `lib/core/client.dart:257`, editor `lib/core/http_client.dart:59`,
  portal `lib/core/client.dart:55`); failures logged only
  `exc=minified:HJ` (`notechondria_shared/lib/src/http/http_client_internals_mixin.dart:134,154`)
  and the HTML-instead-of-JSON error (`:342`) was never logged; editor
  `lib/core/auth_flows.dart:187` and portal `lib/core/bootstrap.dart:163`
  dropped the session-restore cause in `catch (_)`. FIX: shared
  `parseIcalEvents`, local calendar store
  (`notechondria.planner.local_calendar_feeds`, local-archive shape) used
  when signed out, offline, or when the upload fails; URL subscribe stays
  cloud-only with an inline §1.8 explanation; shared `copyable_feedback.dart`
  (`CopyMessageButton`, `showCopyableSnackBar`, `SelectableMessageText`)
  behind `showMessage`, `FeedbackText`, `ConfirmWithDelayDialog`,
  `LoadErrorBanner`, `StartupFailureView`, and the OAuth errors;
  `startupStep` + `describeRequestFailure` records for local_state, config,
  handshake, session_restore, oauth_callback, initial_data in all three
  apps; handshake through `send` (one handshake per start, reused by the
  version banner); `#nc-boot` is now a static copy of the splash header and
  the web splash skips its fade. REVIEW FIXES (second pass): Settings'
  API-base check says `API base not changed: <App>.Sync.Settings/save —
  handshake with <url> failed: <cause>.`; the stored log is merged right
  after the store load and again from `_handleBootstrapFailure`
  (`_LocalAppStore.loadLogs`), so a failed start persists its lines; the
  signed-in upload-failure fallback shows as a 10s warning (dialog still
  closes) and its push log uses the redacted cause; the `initial_data`
  outcome reports a fallback as WARNING; the `#nc-boot` English-only status
  is recorded in TODO. VERIFIED (Docker
  `ghcr.io/cirruslabs/flutter:stable`, Flutter 3.44.0, one container at a
  time, `--memory 6g` + `timeout`): analyze 0 errors in all four packages,
  no new issues except one `use_string_in_part_of_directives` info on the
  new planner part file; tests editor 19, planner 14, portal 16 pass;
  shared 89 pass plus the 3 `version_update_banner_test.dart` failures that
  already failed on HEAD (baseline: 67 pass + the same 3). CI-equivalent
  `smoke_test.dart` runs pass (5 / 13 / 15). Pages-equivalent release builds
  succeed (base href `/Notechondria/<app>/`, `#nc-boot` without spinner,
  loader unchanged, bundles `"0.1.199"`). Local preview rebuilt with
  `scripts/local_remote_deploy.sh up` (only `127.0.0.1:9068` published;
  front-page 200 JSON; backend 0.1.198, so the expected "A new version is
  rolling out ... (v0.1.199 -> v0.1.198)" banner shows). Playwright Chromium
  on the preview: signed-out import of a one-event .ics succeeds, survives
  a reload, and its SnackBar Copy copies the full message, both with the
  live backend and with the gateway upstream black-holed
  (`REMOTE_BACKEND_ORIGIN=http://192.0.2.1`); the empty .ics error is
  inline, "Copy message" copies it, Tab reaches the button and Enter copies;
  mouse drag + Ctrl+C copies the text (semantics off). Timed bursts (32
  frames every 250ms) show one loading surface and no spinner in all three
  apps, live, in-page black-holed, and gateway black-holed; logs carry step
  durations and `timeout after 10s (server did not respond)`, and the
  `initial_data` outcome is a WARNING when black-holed. A refused
  upstream now shows the 5xx banner (first pass; that path is unchanged
  by the second pass). NOT RUN / LIMITS: CI itself, Firefox
  and Safari, iOS/Android, the real Pages deploy, a screen reader. With
  Flutter semantics enabled, mouse selection + Ctrl+C does not copy (the
  Copy button does). This kernel discards `docker --memory` and rejects
  `--cpus` (cgroup v2 threaded), so caps were not enforced
  (`HostConfig.Memory=0`); runs relied on `timeout` and sequencing. Host:
  61 GiB / 16 cores, about 56 GiB free. l10n keys were hand-spliced
  (`flutter gen-l10n` still fails on `activityWeightN`); the generated
  l10n files were already over the 1000-line cap. Evidence (not
  committed): `.agents/tasks/phase1-evidence/`, summary in
  `.agents/tasks/phase1-verification.md`.

- 2026-10-16 (repo tooling + docs, no VERSION bump; stays 0.1.198):
  APP_VERSION stamping for Docker/Jenkins frontend builds and a local
  preview redeploy. ROOT CAUSE of the local "v0.1.21 → v0.1.197" banner:
  `frontend/*/lib/core/helpers.dart` defaults APP_VERSION to 0.1.21 and
  only the Pages/release workflows passed it. Each app Dockerfile now takes
  an `APP_VERSION` build arg (empty means the define is omitted, with a
  §1.8 warning, never an empty string). `scripts/local_remote_deploy.sh`
  and `deployment/jenkins/scripts/deploy_frontends.sh` read `VERSION` and
  stop if it is empty; the per-app compose files forward the arg. Local
  preview containers now use `--restart unless-stopped` (`down` still
  removes them). SECURITY FIX in a touched file: the per-app compose files
  published 9061-9063 on all interfaces; they now bind `127.0.0.1` (the
  Jenkins gateway reaches the apps over the shared network, and
  `verify_deployment.sh` checks the gateway on 127.0.0.1, so nothing used
  the wide bind). Verified: sequential rebuild via `up` (exit 0), only
  `127.0.0.1:9068->80/tcp` published, front-page 200 application/json,
  each bundle's dominant version "0.1.198" (no "0.1.21"), headless
  Playwright Chromium renders all three local and all three Pages apps
  with no banner and no console errors. The empty-VERSION preflight and the
  Dockerfile's empty-arg branch were checked in isolation. NOT run: a
  Jenkins pipeline (deploy_frontends.sh syntax-checked only), `docker
  compose config` (no compose plugin on this host), Flutter analyze/tests
  (no Dart change). `docker run --memory` caps are still discarded by this
  kernel. Docs: README, docs/readme.md, docs/index.md,
  docs/deployment/{local_preview (new),deploy,overview}.md,
  docs/development/local_dev.md, docs/client/notechondria_shared.md,
  docs/AGENTS.md (additive note only), docs/TODO.md follow-ups.
- 0.1.198: INCIDENT FIX (owner-reported white screen) + backend-unavailable
  fallbacks. Root cause `.github/workflows/frontend-pages.yml:130`: the
  0.1.196 strip regex also removed `serviceWorkerSettings:e` from the inlined
  flutter.js loader signature, so `_flutter.loader.load()` threw before
  fetching main.dart.js. The line-131 whole-file assert forced that. The strip
  is now scoped to the call site, with the loader asserted byte-identical to
  build/web/flutter.js. Fallbacks: startup requests are bounded by a shared
  StartupRequestBudget (zone value, enforced in HttpClientInternalsMixin.send;
  10s, fail-fast after the first timeout). Also added: the shared
  LoadErrorBanner (Work offline / Retry), a StartupFailureView for a startup
  step that throws, runGuardedApp (zone + PlatformDispatcher + FlutterError +
  non-blank ErrorWidget.builder), and an HTML loader/failure message in every
  web/index.html. Pure moves brought portal app_shell from 1515 to 866 lines
  and planner from 1065 to 912. The shared WideCourseSidebarSection replaced
  two identical private copies. Verified in Docker
  (ghcr.io/cirruslabs/flutter:stable, 3.44.0): analyze 0 errors in all four
  packages; app tests all pass; shared 67 pass, plus 3 failures in
  version_update_banner_test that already fail on unmodified HEAD. Release
  web builds were checked in headless Firefox: the HEAD strip reproduces the
  ReferenceError and now shows the HTML fallback, and the new strip boots all
  three apps against notechondria.trance-0.com. Hang shows the banner after
  ~10s, refused shows it at once, and a missing bootstrap shows the
  script-download message.
  GOTCHAS: (1) `flutter gen-l10n` fails on this SDK
  for the pre-existing `activityWeightN` (int placeholder in a select); the
  new keys were generated from a temp ARB copy and spliced in, leaving
  `activityWeightN` as committed. (2) Tests that call app.main() must restore
  ErrorWidget.builder before the test body ends (flutter_test invariant).
  (3) The version-banner handshake probe keeps an 8s timer; hanging-backend
  widget tests must pump past it. NOT run: Chrome/Safari, iOS/Android
  installs, CI itself (runs after the owner pushes).
  LOCAL DEPLOY: `scripts/local_remote_deploy.sh up|down` builds the three
  app images with the existing Dockerfiles. One nginx gateway
  (`deployment/docker/nginx/local_remote.conf.template`) publishes only
  127.0.0.1:9068 and proxies /api/, /media/, and /static/ to the remote. It
  sends Host $proxy_host and verifies upstream TLS. A proxy is required
  because loopback origins always use same-origin /api/v1. Verified in
  Playwright Chromium and Firefox (Docker, host network). All three apps
  render live remote data. A black-holed origin shows the 10s "Cloud data
  not loaded" banner; a refused origin shows the gateway 502 as "Expected
  JSON ... received HTML", which still lacks the §1.8 parts. GOTCHAS:
  container Chromium without a locale reports `en-US@posix`, and the
  Flutter engine throws RangeError in Intl.Locale before the first frame,
  so pass a locale to headless runs. The Docker build path does not bake
  APP_VERSION (reports 0.1.21).

- 2026-09-09 (Jenkins operations / docs only): reviewed all 16 open issues
  against main 26d21829 and corrected stale browser/low-memory blocker
  wording on #4, #5, and #16 through GitHub. No unverified issue was closed.
  Decision list and remaining acceptance work are recorded in
  `docs/operations/issue-triage-2026-09-09.md`.
  Diagnosed Jenkins webhook follow-up polling failures: Git did not use
  the Windows system proxy, and the job watched all branches. Verified
  the existing loopback proxy, configured Git's repository-specific proxy
  under the Jenkins service account, saved `*/main` in the job, and removed
  its unnecessary public-repository SCM credential reference through
  Jenkins' configuration API after the form did not persist that selection.
  A GitHub-generated ping returned HTTP 200 in 1.45 seconds; a bounded
  Jenkins SCM polling diagnostic inspected in Chrome reported no errors
  and found all four remote heads. No build was scheduled by that probe.
  Added receiver-versus-polling troubleshooting and proxy rollback steps
  to `docs/deployment/deploy.md`. Fast-forwarded the initially clean local
  checkout from 0.1.195 to existing remote 0.1.197 before authoring docs.
  No application code, containers, tests, or deployments were run; no
  version bump is needed for this operations/documentation-only repair.
  A local XML diagnostic failed and echoed sensitive Jenkins configuration
  into tool output; notified the owner to rotate exposed credentials.
  No credential values were copied into repository files. Reviewed the
  README entry points and corrected the docs workflow and issue-tracker
  links. `git diff --check` passed; no application tests are applicable
  to these operations/documentation changes.

- 0.1.197: FEATURE, #31 (owner-reported bug). Note-conflict resolver showed
  only a per-side summary; owner wanted a side-by-side git-diff. Added pure
  diffLines() (LCS, shared/src/utils/line_diff.dart) → aligned DiffRows
  (equal/changed/removed/added; removed-then-added runs paired into changed;
  CRLF normalized) + shared NoteConflictDiffView widget (two-up, monospace,
  height-capped, diff tints). All 3 apps' _showPullConflictDialog now embed
  it over note CONTENT (was excerpts); dialog width responsive. Pure-fn
  tests in portal smoke_test. Shared-widget resolves via each app's
  main.dart barrel import.
- 0.1.196: INCIDENT FIX (owner-reported). Portal web app stuck on load,
  Firefox NS_ERROR on a font. Server side 100% healthy (all assets 200,
  backend <1s). Cause: this Flutter SDK deprecated its service worker and
  ships a self-destroying flutter_service_worker.js, but the bootstrap
  still registered it every load → re-register/unregister churn served a
  broken cached asset mix and never painted. Smoke test can't see it (test
  VM, no SW, empty storage). Fix: set STRIP_SERVICE_WORKER=true repo var +
  hardened the strip step in frontend-pages.yml — remove serviceWorkerSettings
  from _flutter.loader.load() (now matches minified-variable form too, with
  a build-time assert) and KEEP a self-destroying SW (old switch deleted it,
  stranding stale browsers). No SW registered going forward; stuck browsers
  self-heal on next load.
- 0.1.195: UI FIX (owner-reported). Editor Settings showed "Settings"
  twice: the shell nav already labels the destination (l10n.navSettings,
  sidebar/drawer) and settings.dart's body ALSO rendered a
  Text('Settings') headline. Removed the body headline (only main page
  that duplicated its nav label as a body title; kept the intro line).
  Planner/portal already showed it once.
- 0.1.194: BACKEND, #28. GitHub-sync orphan-asset pruning. The push
  builds a delta on base_tree, so deleting a note client-side left its
  assets/notes/<uuid>/ subtree behind forever. Pure
  _orphan_asset_deletions(remote_tree, live_uuids) → Git-tree delete
  entries (sha=None) for note-asset blobs whose uuid isn't live (ONLY
  assets/notes/<uuid>/ blobs; never notes/course/profile/avatar files,
  never tree entries). commit_and_push(prune_asset_uuids=) fetches the
  recursive base tree and deletes in the SAME commit; skips if the tree
  is truncated. push_user_data(prune_orphans=) computes live =
  non-soft-deleted notes; API push endpoint takes a prune_orphans flag
  (defaults false). Pure-fn tests in creators/tests.py
  (OrphanAssetPruneTests). Backend-only → backend-tests.yml authoritative.
- 0.1.193: FEATURE, #11. Course ownership transfer. POST
  courses/<id>/transfer/ (CourseTransferApiView, owner-only): target by
  username/email (case-insensitive); reassigns Course.creator_id; NOTES
  KEEP their own creator_id; drops client_course_id (old owner's local
  id, collides with recipient's unique key); CLEARS the git binding (old
  owner's repo). 403 non-owner / 404 unknown / 400 self|missing / 409
  title collision (titles unique per creator). Frontend: transferCourse
  client method + "Transfer ownership" section in the course-edit dialog
  (portal course.dart, planner activity.dart), confirm-guarded; editor
  has no such modal. Tests in courses/tests.py. No local Django (host
  py3.14 vs 3.11 pins) → backend-tests.yml is the authoritative run,
  checked via the public Actions API; py_compile + urls_test reachability
  verified locally.
- 0.1.192: SECURITY, #13. Offline cache (drafts/courses/events) is
  per-ORIGIN, shared by every user who signs in on the device. It had no
  owner stamp, so on a shared machine user B could see + push user A's
  offline drafts into B's cloud. Fix: pure resolveLocalDataOwner()
  (claimed/sameUser/foreignUser) + _reconcileLocalDataOwner at sign-in
  stamps local_data_owner and sets foreign_local_data_owner when the
  cache belongs to someone else — WITHOUT retagging (retag would let it
  sync as the new user). Foreign → post-login auto-push is skipped AND
  _syncAllLocalData refuses in all 3 apps. Escape: clear local data or
  sign in as the prior owner. CI test: portal smoke_test covers the pure
  fn (shared pkg tests aren't CI-run; no local Flutter SDK).
- 0.1.187: LOGIN FIX. launchOAuth used Uri.base.replace(queryParameters:
  {}) for redirect_uri — .replace() KEEPS the fragment, and hash routing
  (0.1.179/0.1.186) put #/settings in the URL right where the sign-in
  button lives → redirect_uri=…/#/settings failed Casdoor exact-match →
  IdP never redirected back → zero logs anywhere (backend never called).
  Fix: removeFragment() first; added launch log (redirect_uri visible)
  + callback-received log. LESSON: URL-shape changes (adding fragments)
  can silently break OAuth exact-match redirect_uri — grep every
  Uri.base-derived redirect construction when touching routing.
- 0.1.186: in-note nav + full-screen URLs. ROOT CAUSE of dead "what to
  read next" links: course view opened notes via bare _NoteViewerDialog
  with NO onFollowLink/routing (the resolver itself was fine) — course/
  module note opens now use the shell routed viewer (#/note/<uuid>).
  Resolver: strip .html, retry site-root-absolute links with the source
  git_path content-root prefix. Portal module URLs
  (#/courses/<slug>/m/<key>, sync + cold-start consume-once). Editor+
  planner tab URL sync + boot fragment parse (planner got
  replaceBrowserPath shim; editor reuses browserReplaceState; its
  #/notes/<uuid> deep links unaffected). Dialogs stay URL-less by spec.
- 0.1.185: course loading PERF. Measured prod: courses/22/notes/ = 16.2s
  (317KB, unpaginated); root cause = storage-network N+1 — per-row author
  payload did ensure_creator_avatar + mirrored_avatar_is_fresh, each an
  R2 storage.exists() HEAD (~386 HEADs/request for ONE author). Fixes:
  creator_summary_payload = zero-I/O pure field reads + per-request memo
  by creator id; mirrored_avatar_is_fresh field-only; CourseNotesApiView
  limit/offset envelope (bare list preserved sans limit). Portal:
  open-course = openCourse ∥ first-10-notes page, course-list refresh
  backgrounded, loading bar gates the view (no stale recent_notes
  placeholder render), infinite scroll streams 20/page. LESSON: never put
  storage.exists()/writes in per-row serializer paths; measure with curl
  -w time_total before optimizing. CourseNotesPerformanceTests guard the
  contract (storage patched to raise).
- 0.1.184: avatar ROOT CAUSE found by live CORS probe — Casdoor serves
  avatars with NO CORS headers; Flutter web refuses cross-origin images
  without CORS (our CDN sends proper CORS). Fix: mirror_remote_avatar on
  Casdoor login (Creator.avatar_mirrored_from, migration 0036; 8s/8MB/
  image-only caps; idempotent per URL) → image_url (effective) serves the
  mirrored R2 copy; bylines flipped to image_url-first. Heals per-account
  on next login. Editor sidebar: was listing the ENTIRE public course
  catalog to every user (new accounts "saw projects they never
  subscribed") — now owned+subscribed only; no auto-subscribe existed.
  AvatarMirrorTests added.
- 0.1.183: CI FIX + cross-app dialogs. 0.1.182 editor avatar fix used
  avatarFallbackUrl inside _LearnerNoteCardBody without the field (CI
  compile fail at learner.dart:762) — field/ctor/call-site threaded.
  LESSON re-confirmed: variables computed in an outer builder are not
  visible in extracted card-body widgets; grep the USE site's class
  before adding references. Course dropdown: portal dialogs now render it
  unconditionally (was gated on courses.isNotEmpty → invisible while the
  session bug emptied the list); planner create dialog ported (courseId
  through page+FAB typedefs → _createPlannerEvent local+cloud payloads;
  weight labels too); editor has no event dialog. Version banner now
  shows (v<current> → v<remote>).
- 0.1.182: ROOT CAUSE round. Portal sessions were memory-only (editor
  persisted, portal no-op) — every reload silently signed out, explaining
  "no login info" (#7), missing subscribed courses (#6), missing activity
  category dropdown (#2), and "new project missing" (#8). Ported editor
  session persistence (save/load/clear + boot _restoreSession w/
  /auth/session/ validation). Also: placeholder days keep the hour grid +
  drag-create in empty/offline weeks (#3); create-course dialog hue +
  cover URL (#5) + GitHub repo import (create→bind→import, new client
  setCourseGit/importCourseGit + _put helper) (#9); subscribed list
  ordered by last view (#6); editor sidebar ordered by recency (#8);
  avatar fix BOTH apps: pulled drafts kept stub "Local Draft" author
  (post-0.1.180 pull made it visible) → real author passthrough + editor
  got the portal's fallbackUrl avatar chain. #1/#4 were already in
  unpushed 0.1.181. Owner pushes manually; Pages CI validates after.
- 0.1.181: activity wide-calendar round. Red now-line (today column dot+
  bar, minute repaint timer) + red HH:MM on the hour axis. Ctrl+scroll
  zoom ROOT CAUSE: browser page-zoom eats ctrl+wheel on web — index.html
  wheel listener {passive:false} preventDefault when ctrl/meta; Flutter
  handler existed since 0.1.163. Event↔course: course dropdown in create
  (FAB/month/drag) + edit dialogs (default Inbox=null; courseId threaded
  through onCreatePlannerEvent typedefs ×3 + _createPlannerEvent local+
  cloud payloads — replaced the silent _selectedCourse binding); details
  dialog shows course + importance. Filter bar unchanged (renders w/ ≥1
  course; absence on device = stale PWA bundle → reload toast).
- 0.1.180: startup image (portal prefs; URL or ≤50MB upload via
  LocalAttachmentStore, cap 20→50MB; _CustomSplashOverlay BoxFit.cover,
  tap-skip), keep-offline-on-login checkbox (default keep → background
  _pullCloudNotesToLocal merge w/ existing conflict dialog + last_edit
  stamps; unchecked → drafts cleared on sign-in), course-edit entry
  (planner filter-bar port + settings button w/ all-courses tooltip +
  edit dialog title/desc/hue via new client.updateCourse in BOTH apps;
  portal course-detail owner Edit button), front-page carousel now
  public-note-only (stale Inbox bucket off everyone's front page,
  FrontPageCarouselTests). All Dart bracket-balanced; Pages CI is the
  gate.
- 0.1.179: portal URL routing. MaterialApp home→onGenerateRoute/
  onGenerateInitialRoutes; URL map #/ #/notes #/courses[/<slug>] #/activity
  #/settings #/note/<uuid>. In-session sync via replaceBrowserPath
  (history.replaceState on the hash). _NoteRoutePage (preloaded in-session,
  uuid-fetch cold start, per-hop routes for in-course links, shared
  top-level _matchNoteLinkTarget). client.getNoteDetailByUuid added.
  Backend can_access_note + ACTIVE course subscribers (read-only) →
  NoteUrlAccessPolicyTests. Portal has no client-side token persistence,
  so cold-start private URLs prompt sign-in. Editor/planner routing port =
  TODO.
- 0.1.178: calendar/course feature batch — foundations + #4 + #6-core.
  Backend (CI-green): Course.color_hue (migration courses/0007, serializer
  read + write + PATCH, validated 0-359), Note.module (migration
  notes/0021, populated on git-import from adapter grouping, summary
  serializer), planner_event_payload embeds course{id,title,slug,color_hue}.
  Frontend (Pages-validated): #4 course view groups notes by note.module
  (imported Veronica-7 → cv/dnn/fundamentals/llm/transformer-era) + dropped
  fabricated objectives/assignments/discussion placeholders; #6 HSV event
  colours (hue=course, saturation=importance, value=theme). Tests:
  CourseHueAndModuleTests. Deferred to TODO with reasoning: #5 event
  detail+course selector, #8 course modal + owner transfer, #6 hue button,
  #3 lazy load, #1 drag/now-line/15-min snap, #2 ctrl+scroll zoom, #7
  offline-cache ownership — the interaction/architecture-heavy ones want a
  local Flutter build to validate (no local Flutter here; Pages CI is the
  only Dart gate, so large blind gesture/dialog rewrites are high-risk).
- 0.1.177: portal UI bug batch (1-7) + note-name foundation & in-course
  link resolution (8). Frontend fixes shipped in 3 CI-validated batches
  (batches 1-2 built green on Pages before batch 3). Blockquote styleSheet,
  note-card avatar (avatar_url→image_url), responsive/filled heatmap (year
  window + full-width cells), heatmap tooltip, removed feedCourseMetaHint,
  courses PageView carousel + dot selector, weight labels
  (Trivial..Fatal). Bug 8 core: Note.name (slug, unique-per-course,
  migration 0020 + backfill, auto-derived from git_path/title, deduped),
  exposed on serializers; viewer onTapLink → _followNoteLink resolves
  relative links to sibling notes by repo-path then name. Shareable
  per-note browser URLs (Navigator 2.0 / url-strategy) DEFERRED to TODO —
  needs a local Flutter build to migrate app_shell safely. No local Flutter
  here; Pages CI is the Dart gate. NoteNamePerCourseTests added; django CI
  is the backend gate.
- 0.1.176: FIX course sync = one atomic commit (Git Data API). Found by
  running the real Veronica-7 migration on prod: import worked (193 notes /
  6 modules / 0 warnings, idempotent) but the first sync 503'd after 120s —
  _commit_files (0.1.174) did one Contents-API PUT per file = 193 commits,
  timed out, partial/non-atomic, ~70 junk commits on the fork. Rewrote
  _commit_files to GET ref → GET commit → POST trees(base_tree+all files) →
  short-circuit if tree unchanged → POST commit → PATCH ref. Atomic, fast,
  one commit. Exposed git_path on NoteDetailSerializer (was persisted but
  invisible). Tests mock requests (50 files → 1 tree/1 commit/1 patch; no
  commit when tree unchanged). Reset the fork's main to the clean config
  commit after the buggy partial push. Re-verify sync after deploy.
- 0.1.175: GitHub App binding over MCP/CLI + Veronica-7 adapter validation.
  Extracted github_sync.list_installation_repositories (shared by REST
  repo-picker + new tool). Three new MCP/CLI tools (45→48):
  github_app_status (GET status), connect_github_app (POST callback,
  idempotent installation-id link), list_github_repos (GET repos). MCP
  tests mock the repo-list network; CLI 29 tests / 48 tools. Validated the
  adapter read-only against the real Veronica-7 tree (211 blobs/195 md):
  preset→vitepress, .vitepress excluded, no leakage, 6 modules/193 notes/0
  warnings — no adapter bug. Noted imported-note order gap (no sort_order;
  order preserved in custom_meta) as a TODO. py_compile clean; django CI
  is the gate.
- 0.1.174: course git sync (notes → repo), lazy-on-request. course_repo.py
  compose_markdown/load_frontmatter_dict + frontmatter on import;
  git_service serialize_course_for_sync + _commit_files (Contents API PUT
  via App token) + sync_course_to_repo (clears git_pending_since, sets
  git_last_synced_at, GIT_SYNC log) + mark_course_pending +
  flush_due_course_syncs (row-locked select_for_update, best-effort).
  POST courses/<id>/git/sync/; arm_course_sync in the 3 note-write paths;
  flush wired into CourseListApiView.get. MCP/CLI sync_course_git (parity
  44→45). Django tests mock _commit_files (sync clears pending + logs;
  arm-on-edit; flush fires past timeout, skips within). py_compile + 26
  CLI tests pass (45 tools); django CI is the gate.
- 0.1.173: course git import. Note.git_path (migration 0019); courses/
  git_service.py (fetch_course_repo App-token reader + import_course_from_repo
  idempotent note upsert by git_path, GIT_IMPORT log); public token wrappers
  on github_sync; POST courses/<id>/git/import/ + MCP/CLI import_course_git
  (parity 43→44). Tests mock the network fetch (REST idempotent import +
  no-integration 400; MCP create). py_compile + 26 CLI tests pass; django
  CI is the gate.
- 0.1.172: course-repo adapter foundation. Django-free
  courses/course_repo.py (config + presets + `**`-glob + frontmatter +
  module/title/order parser), grounded in the real Veronica-7 VitePress
  layout; markdown-only (MDX skipped+warned). Added PyYAML dep (both req
  files) since frontmatter/config are YAML — the repo previously forced
  JSON-only to avoid the dep. Published the standard at
  docs/integrations/course-repo-format.md. Locked architecture in TODO:
  per-user App auth, lazy-on-request, adapter-not-restructure. Verified:
  py_compile + standalone parser assertions pass; 3 CourseRepoAdapterTests
  added. django CI installs PyYAML — watch that step.
- 0.1.171: MCP/CLI course-git tools. Factored bind/unlink into
  notes.services (apply_course_git_binding/unlink_course_git/
  course_git_payload/CourseGitError/GIT_REPO_RE) so REST view + both MCP
  servers share one path; added get_course_git/set_course_git to backend
  mcp + CLI (parity 41→43, updated the count test + docs/server/mcp.md);
  CLI BackendClient gained put(). Tests: backend MCP set/get/unlink, CLI
  dispatch (GET/PUT/DELETE). py_compile + 26 CLI tests pass; django/cli
  CI is the gate.
- 0.1.170: course↔GitHub binding backend. `CourseGitBindingApiView`
  (courses/<id>/git/ GET/PUT/DELETE, owner-only, owner/name validation),
  owner-only `git` on CourseSerializer, `GIT_*` operation-log types +
  effective logs on bind/unlink. 2 tests (bind/get/unlink + owner-only
  403/null). No migration (choices only). py_compile OK; django suite is
  the CI gate. Lazy-sync worker + import + selector UI + template-repo
  creation (needs Nesbitt-bot PAT) still pending.
- 0.1.169: activity course filter. `_ActivityPage` → StatefulWidget with a
  `_CourseFilterBar` above the calendar; filters grid + deadlines by
  course_id; app_shell passes the merged courses list; `activityAllCourses`
  l10n across ARB + generated AppLocalizations. Verified brace balance +
  ARB parse + no un-prefixed field leaks; Flutter build is the CI gate.
- 0.1.168: build fix — threaded `onEventLongPress` into `_MonthDayCell`
  (0.1.167 added it to `_MonthCalendarGrid` only, so the month chips'
  build referenced an undefined member and the Flutter build failed).
  Reinforces LLM_CHECK item 1/5: local brace/JSON checks don't catch
  undefined-name errors — the CI Flutter build is the real gate for Dart.
- 0.1.167: activity event UI. Per-course palette + luminance-derived ink
  (dark-theme legible); hold/right-click opens a new edit dialog with the
  full recurrence rule (freq/interval/end-date-or-count) that PATCHes the
  0.1.164 backend fields; new `_updatePlannerEvent` handler threaded
  app_shell→ActivityPage→WideWeekCalendar→tiles; `activityEditEvent` +
  `activityRepeat*` l10n across ARB and generated AppLocalizations (en+zh).
  Verified with interpolation-aware Dart brace check + ARB JSON parse;
  caught a `num.clamp`→int slip pre-push. Flutter build not run locally.
  Course filter + planner_app parity deferred.
- 0.1.166: activity import feedback. Backend `summarize_calendar_feed` +
  `import_summary` on the calendar-feed POST (2 tests). Portal shows a
  success/failure result modal after ICS import/subscribe; callback types
  now return the summary; added `commonOk`/`activityImport*` l10n to the
  ARB and committed generated `AppLocalizations` (en+zh). Verified with
  py_compile, ARB JSON parse, and an interpolation-aware Dart brace check;
  Flutter build not run locally — `frontend-pages.yml` is the authority.
  planner_app import-feedback parity deferred (its own activity copies).
- 0.1.165: made `backend-tests.yml` green. Rewrote the CLI `BackendClient`
  on stdlib `urllib` (dropped the `requests` dependency) so the "stdlib
  only" `cli-tests` job stops dying on `ModuleNotFoundError`. Fixed the
  0.1.163 `test_settings_payload_exposes_local_upload_separately` assertion
  (a default local avatar always exists). Both jobs had been red on the
  host's blind spot: `requests` is installed here and the Django suite
  can't run here at all. CI is the authority post-push.
- 0.1.164: added recurring-event rule fields to `PlannerEvent` (+ additive
  migration), window expansion in `calendar_week_payload`, serializer/view
  persistence, MCP/CLI `create_event`/`update_event` parity, and three
  `HeatmapApiTests` cases. Added additive git-binding fields to `Course`
  (foundation only; endpoints/worker/UI tracked in TODO). Verified with
  `python3 -m py_compile` on every edited module; full Django test run and
  Flutter builds NOT run locally (no interpreter/toolchain on host) —
  `backend-tests.yml` is the authority post-push.
- Fixed Jenkins deploy invocation to pass `project_dir` and `env_path` in the order required by `deployment/scripts/deploy_backend.sh`.
- Fixed a visible separator encoding issue in the Flutter front page subtitle.
- Made the selected course stateful across course, learner, and activity views.
- Expanded Flutter widget coverage for course selection flow.
- Added `CODEX.md` and updated repo links.
- Backend verification was blocked because the available `python.exe` resolves to the Windows Store shim rather than a runnable interpreter.
- Flutter verification was attempted through the installed `flutter.bat`, but the command did not complete within the allotted timeout in this environment.
- Switched Jenkins backup and test execution to Docker-native scripts so the host no longer needs `pg_dump` or `python`.
- Fixed Docker deployment mismatches: compose stack naming, separate `db` service usage, database name wiring, and app env injection.
- Re-truncated the sample deployment secret to `dwMlZWVt...jpZOJG2z` after it had previously been written too broadly.
- Updated the backup step to skip cleanly on first deployment when the database role/database does not exist yet, instead of failing the whole pipeline.
- Added a reminder that any tool referenced by container scripts, such as `nc` in `entrypoint.sh`, must be installed in the image build.
- Added a reminder that container wait logic must have an explicit timeout, and internal Compose service connections should use service names like `db` rather than host-local addresses.
- Added a reminder that standalone frontend and backend Docker stacks must share an explicit Docker network for service-to-service proxying; do not point container-to-container traffic at host `localhost` or `host.docker.internal` unless that routing was actually verified on the target machine.
- Switched Jenkins env loading to Environment Injector style variables rendered by `prepare_env.sh`, so the pipeline no longer depends on a secret-file credential being wired correctly.
- Removed shell `source` parsing from the backup script because Environment Injector values can contain spaces, which breaks naive `.env` sourcing.
- Documented that public-repo Pipeline SCM jobs should not keep unnecessary Git credentials attached in Jenkins job configuration.
- Fixed the test stage so `settings_test` no longer depends on the production entrypoint or a live postgres container.
- Added a database preflight for deploys and an optional `DB_AUTO_REINIT_IF_MISMATCH=True` path for disposable environments with mismatched persistent postgres volumes.
- Added a reminder that containerized test commands should set `DJANGO_SETTINGS_MODULE` and `PYTHONPATH` explicitly when import resolution is environment-sensitive.
- Removed the Compose volume that masked `/home/notechondria`, because mounting over the image code directory can create stale or missing-package failures that look like random import bugs.
- Added a reminder that filesystem paths used by Django settings, especially log directories, must match the directories created in the image or be created at runtime before logging initializes.
- Added a reminder that code should not assume runtime assets live under `STATIC_ROOT` unless `collectstatic` has definitely run; source static fallbacks need to exist for debug/test paths.
- Separated host-exposed ports from fixed in-container service ports so the stack can avoid occupied host ports without breaking in-stack routing.
- Added a reminder that optional Django apps must be guarded consistently in both `INSTALLED_APPS` and URL includes, otherwise boot can fail on missing modules that are not actually required for deployment.
- Added a reminder that every package referenced by `INSTALLED_APPS` must exist in `backend/requirements.txt`, and fresh CI builds should not rely on cached images when debugging dependency drift.
- Added a reminder that Django URL includes must be guarded consistently with optional `INSTALLED_APPS` entries, or tests and deploys can fail even after settings remove those apps.
- Added a reminder that CI image rebuilds should use `--pull --no-cache` when the goal is to eliminate stale dependency and base-image state during Jenkins debugging.
- Added a reminder that Docker service networking must never be tied to `DEBUG`; database host resolution should come from env (`POSTGRE_HOST=db` in Compose), not a `localhost` fallback triggered by debug mode.
- Added a reminder that database preflight checks must verify the same TCP username/password path the app uses, not just local-socket readiness from inside the postgres container.
- Added a reminder that material project-shape changes must be recorded in `CODEX.md`, including how to prompt an AI run to recreate the new shape.
- Reworked the Flutter learner flow so recent notes stay primary, note reading happens in dialogs, and the markdown preview is explicitly scrollable to avoid overflow regressions.
- Added inline LaTeX markdown rendering, week-calendar activity views, note-session calendar events, theme/API-base settings, and frontend/API debug surfaces.
- Split the oversized Flutter `main.dart` into a thin entrypoint, shared `core/` and `components/` libraries, plus dedicated `front`, `learner`, `course`, `activity`, and `settings` module files.
- Fixed the week-activity calendar test to use a current-week iCal event instead of a stale hard-coded date, and broadened iCal datetime parsing to accept both second-level and minute-level timestamps.
- Added standalone frontend Docker build/deploy files plus Jenkins parallel backend/frontend test and deploy stages, and extended deployment env generation with frontend/admin/SMTP variables needed by the current stack shape.
- Hardened backend static serving so deploy readiness now depends on Django admin and DRF assets actually existing in the shared `/home/staticfiles` volume before nginx is treated as healthy.
- Backend verification remained blocked in this environment because only the Windows Store `python.exe` shim is present and Docker daemon access is denied.
- Flutter static verification succeeded only at the `dart format` parsing level; `dart analyze` still fails here with a Windows access-denied error while spawning `dartaotruntime.exe`.
- Added backend models and APIs for synced course subscriptions/order (`CourseSubscription`, `CourseOperationLog`), note recycle bin, idempotent `client_draft_id` sync, planner completion state, and creator app-settings mirroring.
- Reworked the Flutter shell toward distinct signed-out local drafts vs signed-in cloud notes, backend-synced course ordering, recycle-bin management, avatar upload, local stats, and local app-settings persistence.
- Replaced the front page hero with a carousel-oriented surface and richer public-note cards, rewired course/activity/settings modules to the new backend payload shape, and added one-click frontend log copy plus stats UI.
- Updated backend tests for auth-only notes, recycle bin flows, client-draft idempotency, course subscription/open ordering, planner completion filtering, and creator app-settings mirror responses.
- Fixed two follow-up CI failures by returning `count` from the recycle-bin empty endpoint and marking `/sdks/flutter` as a Git safe directory inside the frontend Docker build before `flutter pub get`.
- Changed the frontend Docker build back to a non-root user and explicitly granted that user ownership of `/sdks/flutter`, `/app`, and `/home/frontend` so Flutter can update its cache without the root warning or the earlier `engine.stamp` permission failure.
- Removed the extra frontend host-port mapping and standardized the standalone frontend back onto `FRONTEND_HOST_PORT=9060`; do not assume ports like `8080`, `80`, or `443` are unused on an unknown host.
- Added real sample directories and cover metadata for `meaning-of-work-in-age-of-ai` and `self-identity-and-expression-in-modern-arts`, and updated bootstrap to load each course from `sample/<slug>/course.json`.
- Fixed a Flutter null-safety compile break in `frontend/lib/app_shell.dart` by separating local-draft saves from authenticated cloud-note saves before calling `updateNote(...)`.
- Fixed Flutter widget-test timeouts caused by the 30-second front-page carousel timer by disabling auto-slide under test bindings and making `widget_test.dart` use bounded pumps instead of `pumpAndSettle()`.
- Split Jenkins into independent backend and frontend release tracks so frontend failures no longer block backend deployment; frontend failures now mark the build unstable instead.
- Verification is still incomplete in this environment: `flutter analyze` and `dart analyze` both timed out here, so the latest Flutter integration should be treated as source-updated but not execution-verified.
- Fixed a Dart parse/type break in `frontend/lib/app_shell.dart` by avoiding null-aware map indexing directly inside ternary branches when updating local fallback profile values.
- Hardened backend deployment against Windows-host path leakage by normalizing `PRODUCTION_STATIC_ROOT` and `PRODUCTION_MEDIA_ROOT` in both `prepare_env.sh` and the backend entrypoint before migrations and `collectstatic`.
- Made backend deploy explicitly rerun `migrate --noinput`, `bootstrap_platform`, and `collectstatic --noinput --clear` after the new app container becomes healthy, then wait for stack health again so Jenkins deploys verify the final runtime state.
- Hardened seeded course asset lookup to search multiple runtime sample roots, including `/home/sample`, and changed the backend Dockerfile to copy `sample/` into `/home/sample/` explicitly.
- Normalized the frontend deployment contract around `FRONTEND_API_BASE_URL` as an absolute browser-facing URL instead of a slash-prefixed route, because Git Bash on Windows can path-convert `/api/v1` into a broken `C:/Program Files/Git/api/v1` Docker build argument.
- Frontend deploy/test scripts now explicitly unset shell overrides such as `FRONTEND_API_BASE_URL` and disable MSYS path conversion for Docker commands so Jenkins-host environment variables cannot silently override the normalized `.env.deploy` value during build.
- Reset the fork `codex` branch back to `upstream/codex` and preserved the earlier misfire state on a backup branch before restarting the split work.
- Installed Flutter from git source on arm64 Linux and used that toolchain successfully for local smoke tests and web builds.
- Replaced the tracked root frontend monolith with exactly three tracked app directories: `frontend/editor_app`, `frontend/planner_app`, and `frontend/portal_app`.
- Added app-local `Dockerfile`, `docker-compose.yml`, and nginx template files for all three frontend apps.
- Added GitHub Pages workflows that build/test/deploy the three frontend apps independently from the `codex` branch.
- Replaced the split Pages workflows with a single combined pipeline to avoid gh-pages push races and workflow cancellation.
- Reorganized deployment into method-specific folders:
  - `deployment/jenkins/`
  - `deployment/docker/`
  - `deployment/render/`
- Moved environment samples into deployment-method folders and removed the stale root `sample.env`.
- Added root full-stack `docker-compose.yml`, root `render-deploy.sh`, and a full-stack Jenkins pipeline wired to deployment-specific helper scripts.
- Backend Docker build now copies `AGENTS.md` instead of the removed `CODEX.md`.
- `bootstrap_platform` runtime lookup now accepts `AGENTS.md` first and falls back to `CODEX.md`, fixing Jenkins test/runtime failures after the handoff rename.
- Jenkins pipeline now runs backend/frontend tests in parallel and backend/frontend deploys in parallel, then finalizes the gateway nginx.
- Jenkins test/deploy branches use `catchError(...)` so one side can continue even if the other side fails.
- `render-deploy.sh` now supports sourcing env files from Render secret files (e.g. `/etc/secrets/.env`).
- Added Render-specific backend dependency/runtime files:
  - `backend/requirements-render.txt`
  - `backend/runtime.txt`
  - `backend/.python-version`
  - root `runtime.txt`
  - root `.python-version`
- Backend `requirements.txt` no longer includes `numba` / `llvmlite`, avoiding Python 3.14 build failures in Render's default environment.
- Reproduced and passed the previous Jenkins-failing backend test locally (`HeatmapApiTests.test_admin_can_restore_template_courses_into_partial_catalog`) and the `HeatmapApiTests` suite under `settings_test`.
- Default frontend API behavior now targets `https://notechondria.trance-0.com/api/v1` on GitHub Pages and same-origin `/api/v1` on local browser full-stack deploys.
- Added a root Pages landing page so `/Notechondria/` is not a 404 while the three apps live under subpaths.
- Corrected Pages base-href handling for a GitHub **project site**: builds must use `/Notechondria/editor/`, `/Notechondria/planner/`, and `/Notechondria/portal/` rather than root-level `/editor/`, `/planner/`, `/portal/`.
- Caught and fixed an incomplete workflow patch where planner used the corrected repo-prefixed base path but editor and portal were still building with root-level base paths.
- Caught a second incomplete base-href fix where portal had been corrected but editor was still building with `/editor/`; editor must also use `/Notechondria/editor/` on GitHub project Pages.
- Updated Pages builds to bundle web resources locally (`--no-web-resources-cdn`) and rewrite the final Flutter bootstrap load call to disable service-worker registration in the published output.
- Local verification for the Pages runtime path now includes confirming the built bootstrap ends in `_flutter.loader.load({});` and uses `useLocalCanvasKit: true`.
- Added first-run offline starter workspaces so the split apps render meaningful content without backend/login prerequisites:
  - `editor_app` seeds local notes and a storage-layout example
  - `planner_app` seeds a local course, module discussion notes, and local planner events
  - `portal_app` seeds a minimal router-shell front-page payload
- Planner offline behavior now supports signed-out local planner-event creation/toggling and shows the activity board when local planner data exists.
- Re-ran local `flutter test` and `flutter build web --no-web-resources-cdn` for all three apps after the functionality patch.
- Simplified `editor_app` settings down to the requested three sections: login/sync, editor settings, and debug log.
- Simplified `planner_app` settings down to the requested three sections: login/sync, planner settings, and debug log.
- Added planner deadline ordering weights (`deadline_time_weight`, `deadline_importance_weight`) and used them in offline deadline urgency scoring.
- Added stronger widget smoke tests that assert meaningful first-run content instead of only checking for `MaterialApp`.
- Added `frontend/AGENTS.md` and refreshed `frontend/README.md` to document the three-app split for both humans and agents.
- Added backend-supported editor sync modes:
  - push `normal` keeps both local/cloud
  - push `force` clears signed-in user cloud notes, then uploads local drafts
  - pull `normal` merges remote notes into local drafts
  - pull `force` replaces local drafts with remote notes
- Added a user-scoped backend notes bulk-clear action at `DELETE /api/v1/notes/mine/` for force-push behavior.
- Replaced the planner app's generic front page with a planner-specific dashboard centered on course calendars and upcoming deadlines.
- Added a reminder that `settings_test` must define a non-empty `SECRET_KEY`; otherwise session/messages/request tests fail before reaching application logic.
- Added a reminder that OpenAI/GPT clients must be initialized lazily at call time rather than module import time, or unrelated tests and URL imports can fail without `OPENAI_API_KEY`.
- Re-verified all three apps locally after the planner-home replacement.
- Updated frontend ignore rules to apply recursively so nested Flutter app build output does not pollute the repo.
- Local Django verification now reaches real test discovery/install using `uv`, but still stops at PostgreSQL connection setup because no local database server is present on this host.
- Specialized `portal_app` toward option B: router-shell/orchestrator behavior, `Portal + Settings` navigation only, and launch cards for editor/planner targets instead of retaining the broad integrated copy.
- Removed stale modules from `editor_app`: deleted `front.dart`, `course.dart`, `activity.dart` and their `part` directives; these modules are not used by the editor (visibleIndices: [1, 4]).
- Rewrote `editor_app/app_shell.dart`: sidebar now shows note categories (courses) instead of "Learner View" navigation; compact view uses a three-dot `PopupMenuButton` in the app bar instead of a bottom `NavigationBar`; removed all activity/planner/calendar state and methods; added `_selectedCategoryId`, `_allCategories`, `_buildConfigFileContent()`, `_downloadConfigFile()`.
- Cleaned up unused declarations in `editor_app/app_shell.dart`: removed `_destinations`, `_selectedNavIndex`, `_handleVisibleDestinationSelected`, `_showCompactPageHeader`, `_openNoteViewer`, `_createLocalCourse`.
- Rewrote `editor_app/settings.dart`: removed section numbering ("1.", "2.", "3."); added `onDownloadConfig` parameter; migrated user profile fields (avatar, username, email, motto, social link) into the "Login and sync" section; added "Configuration" section with config file download and maintenance actions; simplified "Debug log" to only show recent UI logs with copy button (removed `_ApiDebugCard` verbose display).
- Simplified `portal_app/settings.dart`: removed "Stats" section and `_StatChip` widget; replaced "API debug" + "Frontend logs" sections with a single "Debug log" card showing only recent UI logs.
- Simplified `planner_app/settings.dart`: removed section numbering ("1.", "2.", "3."); replaced verbose `_ApiDebugCard` in debug section with simplified UI-only log view.
- Split large `editor_app` files: `learner.dart` (1493 lines) split into `learner.dart` (563), `note_editor.dart` (707), `note_metadata.dart` (225); auth dialogs extracted from `settings.dart` (1135) into `components/auth_dialogs.dart` (456), leaving `settings.dart` at 683.
- `app_shell.dart` (2481) and `client.dart` (812) remain above the 500-line target; `app_shell.dart` is a single stateful class and `client.dart` is an interface+implementation pair — splitting further requires mixin-based architecture changes.
- All three frontend apps (`editor_app`, `planner_app`, `portal_app`) verified with `flutter build web --no-tree-shake-icons` after changes.
- Portal and planner apps still contain stale modules (`front.dart`, `course.dart`, `activity.dart`, `learner.dart`) that their `visibleIndices` don't use; removing these requires rewriting their respective `app_shell.dart` files (same scale as the editor_app rewrite).
- Added source-filter chips to the shared Debug log card and threaded structured `EditorLogSink` callbacks through editor learner/editor/attachment widgets so module-routed UI events no longer land with an empty source.
- Fixed the editor smoke-test regression where signed-out first-run local drafts were seeded but hidden behind the public-note scope.
- Documented the Editor app's portable archive goal: GitHub-flavored Markdown for prose, JSON/frontmatter for metadata, and normal media files as the durable storage shape.
- Paused Apple Journal import implementation pending the folder-vs-ZIP picker decision: Flutter web can reliably import ZIP files, while recursive selected-folder reads require a desktop-only path.
- Refreshed `frontend/editor_app/pubspec.lock` so the editor web build resolves the shared package's `idb_shim` transitive dependency; editor smoke test and editor web build pass.
- Added four click-run root `scripts/` Python backup/restore tools: PostgreSQL tar backup/restore via `pg_dump`/`pg_restore`, and Cloudflare R2 tar backup/restore via stdlib SigV4 requests that read root `.env`.
- Completed the Editor TODO items: private cloud-category subscriptions now have backend model/API/client/sidebar support, and Settings has an experimental Apple Journal ZIP importer that creates local drafts/categories with sync paused until manual push.
- Added tracked `.gitignore` entries for `scripts/db_backup/` and `scripts/r2_backup/`; removed the project-local docs rule that previously forbade `.gitignore` edits.
- Fast-forwarded `main` to the completed feature branch and added the project-specific branch rule: work directly on `main` unless the owner explicitly names another branch; other branches are backup / provenance branches.
- 0.1.126 (docs-only): surveyed mobile-web compatibility and produced `docs/development/cross_platform_plan.md`. Root-caused the "multi app auth corrupting" symptom: on GitHub Pages all three apps share one origin and use identical `shared_preferences` keys (`notechondria.local_*`, `notechondria.session`, unprefixed `oauth_*`), so they overwrite each other's sessions and drafts; fix tracked as Urgent in `docs/TODO.md` (per-app key namespacing + copy migration). Also recorded: missing viewport meta in all three `web/index.html`, placeholder web identity ("frontend"), no offline launch on Pages (service worker force-disabled) + Safari 7-day ITP eviction risk, and `oauth_callback` hardcoding the editor path. Rewrote the stale Casdoor TODO entry (phases 1-3 already landed in 0.1.95-0.1.101; only 4-5 remain) and added a tutorials-as-public-courses plan. No code changed, so no Flutter/Django test runs this round.
- 0.1.127: implemented the three owner decisions (service worker re-enabled with update toast + STRIP_SERVICE_WORKER kill switch; What's-New overlay replacing course-based tutorials, with Creator.last_seen_versions tracking; permanent email/password fallback with Casdoor password auto-sync). Fixed the Urgent same-origin storage collision (per-app `notechondria.<app>.*` namespacing + copy migration, OAuth handoff keys included). Live-verified Casdoor ROPC against auth.trance-0.com; found the IdP scrubs the `password` claim (claims-sync path dormant, documented in TODO). Repaired pre-existing failures: 3 stale CasdoorAuthTests (asserted pre-0.1.118 auto-link/auto-provision and pre-0.1.109 signin URL) and 14 NoteAttachmentByUuidApiTests (still used session login dropped at cutover) — both verified failing on unmodified HEAD via worktree before touching. Refreshed planner/portal pubspec.lock (idb_shim resolution; their web builds were broken the same way 0.1.123 fixed for editor). Verified: full backend suite OK (169 tests, Django 4.2.10 venv, settings_test); flutter analyze 0 errors x3; smoke tests pass x3; web builds pass x3 with viewport/title/service-worker spot-checked in built output. Reminder: building with --base-href under Git Bash on Windows needs MSYS_NO_PATHCONV=1 or the path gets rewritten to C:/Program Files/Git/...
- 0.1.128: ported the index repo reaction simulator to Dart (`notechondria_shared/lib/src/reaction_simulator/`, TCA preset + CPK palette, hardcoded 128 particles / energy N(250000,60000)) and made it the splash backdrop, deleting the 840-line `splash_painter.dart`. Dart port over JS embedding because the splash ships in native desktop/mobile builds. Porting pitfall caught by tests: JS for..of tolerates appending to the iterated array (upstream `_ripen` spawns products mid-loop); Dart iterators throw ConcurrentModificationError — iterate a snapshot. Completed the TODO OAuth-callback app-routing item (`state` suffix `_editor|_planner|_portal` -> per-app redirect path; SPA appends `state=app_<id>` to the GitHub App install URL). Owner authorized the `.gitignore` shared-lib negation. Added the "Installing on a phone" docs section. Verified: shared + 3-app analyze 0 errors, all flutter suites pass, 3 web builds pass, full backend suite OK.
- 0.1.129: closed the remaining Cross-platform web shell TODO items except the browser-driver regression test. Generated distinct per-app icons (editor teal E, planner indigo P, portal amber N) at 192/512/maskable + favicon via Pillow (offline, not a runtime dep) and matched manifest theme/background colors to each hue. Added a shared one-time dismissible MaterialBanner (`maybeShowInstallBanner`) nudging mobile-web users to Add to Home Screen, with risk-adaptive copy (signed-out + local drafts -> durability warning); gated by `isMobileWebBrowser()` via a conditional-import probe (web-only, no-op on native/desktop/installed-PWA/flutter-test). Added an editor Settings>Developer "Clear legacy shared storage" action (`_LocalAppStore.clearLegacyKeys`) that removes the pre-0.1.127 unprefixed keys the namespacing migration leaves behind; global to the origin so it clears all three apps. Pitfall: `navigator.standalone` is not in dart:html Navigator and `dart:js_util` did not resolve in the conditional-import analysis context — read it via a `dynamic` cast instead. Verified: analyze 0 errors x4, all flutter suites pass, 3 web builds pass with icons/manifest colors confirmed in output. No backend changes.
- 0.1.130: built the first-run onboarding tour (remaining Tutorials TODO). Chose a layout-agnostic paged intro (concept cards via shared `showOnboardingTour` / `TourStep`) over anchored coach marks, which had deferred the item — coach marks need authoring twice around the 960px breakpoint and break on refactors; the paged tour renders identically on mobile/desktop and needs no per-breakpoint authoring. Per-app `lib/core/onboarding.dart` registries + `_maybeShowOnboarding` (first-run, `onboarding_seen` flag) / `_replayOnboarding` (Settings "View tutorial"). On first boot the tour suppresses the What's-New/install nudges that boot so a new user sees one overlay. Plumbed `onReplayTour` through each settings widget (planner via shared AppPreferencesCard). Pitfall: a Python `.replace` template left doubled `{{`/`}}` braces in the generated onboarding.dart (template was written for `.format`) — caught by analyze, fixed by unescaping. Verified: analyze 0 errors x4, shared suite + 4 new tour tests pass, 3 app smoke tests pass with the tour firing on first boot, 3 web builds pass. No backend changes.
- 0.1.131: fixed the duplicate-Inbox bug. Root cause: pre-0.1.120 builds created real "Inbox" Course rows (is_default=True); 0.1.120 made the uncategorized bucket a client-only render of course_id IS NULL notes, but legacy rows linger and the 0.1.125 migration PROMPT let users dismiss it forever. Fix: backend `cleanup_inbox_courses` mgmt command (courses app) deletes owned "Inbox" courses, reparenting notes to NULL (Note.course_id is SET_NULL so no loss); --dry-run/--limit; 6 tests. Frontend editor: replaced the dismissable prompt with silent auto-migration (`_autoMigrateLegacyInbox` -> `_mergeInboxIntoUncategorized`), removed the dead remove-vs-rename dialog + decision class. Verified no current code path creates an Inbox course. Backend full suite 179 OK, editor analyze 0 errors, smoke + web build pass. Operator must run `python manage.py cleanup_inbox_courses` once on the live DB (runbook: docs/operations/inbox_cleanup.md). Also: started i18n with a plan doc (docs/development/i18n_plan.md) per owner request (en_US + zh_CN, language setting, system default, phased).
- 0.1.132: i18n planning doc (docs/development/i18n_plan.md). Decision: single shared gen-l10n catalog in notechondria_shared with synthetic-package:false + exported AppLocalizations (avoids per-app ARB duplication); locale rides app_settings (system|en|zh, no backend change); system default via null locale + supportedLocales clamp; Language dropdown in shared AppPreferencesCard (editor/portal hand-roll their own); keep AGENTS.md 1.8 diagnostic strings English, localize user-facing consequence only. Phased: editor first, then planner, portal, shared-widget sweep.
- 0.1.133: i18n Phase 1. Validated shared-package gen-l10n: in Flutter 3.38 `synthetic-package` is deprecated/no-op and `output-dir: lib/src/l10n` writes importable Dart that the barrel exports (one catalog for all apps — no per-app ARB duplication). Editor wired end-to-end: MaterialApp delegates/supportedLocales/locale, locale persisted in app_settings mirroring theme_preset, applied via _applyLocalAppSettings (fires new onLocaleChanged), system default for free (null locale -> device clamp), and a Language row (System/English/简体中文) in editor settings that localizes live via AppLocalizations. Only a demo string set translated; bulk editor strings are Phase 1b. Planner/portal untouched but still build against the updated shared package (verified: analyze 0 errors shared+editor, editor smoke, 3 web builds all pass). Gotcha: localizing SHARED widgets would break planner/portal until they also wire the AppLocalizations delegate — so Phase 1 localized only editor-context strings.
- 0.1.134: fixed planner Activity view being sign-in-only. Root cause: the signed-out else branch in planner initial_data._loadInitialData set plannerEvents=const [] and activityWeek=null, wiping the locally-seeded/cached data loaded at boot. Fix: keep the local plannerEvents and rebuild the board via _buildOfflineActivityWeek(); also made _loadActivityWeek rebuild offline when signed out instead of early-returning. Cloud-only data (calendar feeds, recycle bin, cloud notes) still cleared. Verified planner analyze 0 errors + smoke + web build.
- 0.1.135: MCP->CLI migration proposal (docs/integrations/mcp-cli-migration.md). Surveyed backend/mcp: /mcp/ JSON-RPC endpoint, ~44 tools calling Django ORM directly, Bearer ntc_ auth, skill.md served in initialize. Proposal: standalone notechondria-mcp CLI (Python mcp SDK) calling /api/v1/ with the ntc_ key; backend stays source of truth. Additive backend changes only (expose mcp_skill_md over API, audit /api/v1 tool coverage). 5 phases ending in deleting backend/mcp/. Flagged stale auth header (ApiKey nch_live vs Bearer ntc_) in docs/server/mcp.md. Docs-only.
- 0.1.136: Local-data storage visualization (editor first). Backend: /api/v1/handshake/ now returns storage:{backend,label} from STORAGES[default][BACKEND] (cloudflare-r2 vs local-disk); 4 handshake tests. Shared: StorageUsageCard (backend host + storage arch, total used, browser quota+free via navigator.storage.estimate web helper, per-bucket breakdown bars, low-storage suggestions) + conditional-import readStorageEstimate. Editor: HandshakeResult.storageLabel + verifyHandshake on the interface; _LocalAppStore.bucketSizes() (utf8 byte sizes per bucket, session key excluded); _StorageUsageSection gathers bucketSizes + LocalAttachmentStore.totalBytes() + handshake arch probe and renders the card atop the Local data subpage. Planner/portal reuse the shared card as follow-up. Verified: backend suite OK, analyze 0 errors shared+editor, editor smoke, 3 web builds.
- 0.1.137: ran the Inbox DB fix on the LIVE db from this local session (DATABASE_URL from repo-root .env, DJANGO_SETTINGS_MODULE=notechondria.settings; needed psycopg2-binary in backend/.venv). The owned-only sweep found nothing, but a read-only audit found 1 ORPHANED ownerless Inbox course (id=19 slug=inbox-7, 0 notes, 1 subscription) rendering as a duplicate for the subscriber. Added --include-ownerless flag to cleanup_inbox_courses (default still owned-only), test it, ran --dry-run then applied: 0 Inbox courses remain (3 total, was 4). Lesson: a creator-deleted (SET_NULL) Inbox placeholder keeps its subscriptions and shows as a duplicate; the owned-only default missed it.
- 0.1.138: started the MCP->CLI migration (Phase 2). New cli/ Python program (independent of backend/): config (env or ~/.notechondria/config.json), requests client (Bearer ntc_ key), tool registry mirroring backend/mcp/tools.py (notes CRUD, courses, planner events), stdio JSON-RPC 2.0 server (initialize fetches mcp_skill_md as instructions, tools/list, tools/call, ping), __main__ with check+serve, README, 10 unit tests (no network/no MCP SDK, all pass). No backend change needed: ntc_ keys already auth every /api/v1 endpoint and /api/v1/settings/ already returns mcp_skill_md. Owner decisions locked: keep both servers (shared ntc_ auth, 1 key/user), cli/ dir, Python, keep /mcp/ for now. Added the MCP<->CLI parity rule to docs/index.md §0 (every new tool in both servers). Transport hand-rolled (no SDK dep) so it is testable now; can adopt the official mcp SDK later.
- 0.1.139: splash particle density now scales with viewport AREA (was fixed 128, dense on phones / sparse on big monitors). ReactionSimulator.targetParticles = round(w*h / (1920*1080/128)) clamped 24..320; populationTick targets it; the view already calls setSize with constraints so it auto-rescales. Calibrated to 128 at 1920x1080. Updated tests (reference viewport + scaling/clamp). Loosened the population steady-state lower bound to 0.5*target (it oscillates around the 0.6 spawn trigger).
- 0.1.140: i18n Phase 1b. Diagnosed the "language switch does nothing" report: the 0.1.133 mechanism worked but only ~3 strings were translated. Fixed by translating the editor settings surface (menu tiles + 8 subpage app-bar titles + editor-settings rows + caption + debug-log card title) and the shared DebugLogCard MENU chrome (Copy logs/Filters/All sources/level chips/empty states) to en+zh; LOG ROWS + terminal command I/O kept English (greppable). Wired AppLocalizations delegate+supportedLocales into planner/portal MaterialApps (they lacked it — needed for shared widgets; they follow device locale, no Language setting yet). ARB grew 7->~30 keys, regenerated. New debug_log_l10n_test proves en chrome vs zh chrome (复制日志). Verified: analyze 0 errors x4, shared suite + 3 smoke + 3 web builds pass. Gotcha for future: localizing any SHARED widget requires the delegate in ALL apps that use it, else AppLocalizations.of(context) throws.
- 0.1.141: i18n Phase 1c. The user reported the language switch STILL did nothing ("setting saved, no UI change, no debug string"). I had previously (0.1.140) concluded the mechanism worked and only coverage was thin — the user pushed back, so I built a REPRODUCTION test (editor_app/test/locale_switch_test.dart): boot the app with locale=zh pre-persisted in SharedPreferences and assert Localizations.localeOf==zh AND a live nav widget renders Chinese (全部笔记). It PASSED — proving the switch is genuinely sound end-to-end (picker -> _setLocale -> _applyLocalAppSettings -> onLocaleChanged -> _handleLocaleChanged -> setState -> MaterialApp.locale; same path runs at startup via load_local_state). So the real bug was COVERAGE: only deep settings strings were translated, so flipping the language left the navigation + notes feed (what the user actually looks at) in English -> looked broken. Fix: translated the always-visible surfaces — nav/shell (build_helpers compact+wide: All Notes/Categories/New category/Settings/Navigation/Retry/Dismiss), the category create/edit dialogs (app_shell.dart), and the entire home feed (learner.dart: search hints, section headers, empty states, scope dropdown, composer menu, sync card, FAB tooltips). ARB +~50 keys (common*/nav*/category*/feed*). LESSON: when a user says a feature "does nothing" twice, do NOT re-assert it works from reading code — write a runtime reproduction test FIRST. It either finds the real bug or proves the mechanism and redirects you to the actual gap (here: coverage). GOTCHA: the reproduction test must construct NotechondriaApp with the SAME args as main() (initialIndex:1, visibleIndices:[1,4]); the default constructor boots a different index where the nav label is absent and the assertion vacuously mis-fires.
- 0.1.142: Share-link deep-link fix + i18n note viewer/editor menus. (1) DEEP-LINK BUG: share URL editor/#/notes/<uuid> landed on the editor home, no note. Root cause was NOT the parser (well-tested) — it was Flutter's DEFAULT HASH URL STRATEGY: with MaterialApp(home:) and no /notes/<uuid> route table, Flutter normalizes the unmatched initial route and rewrites the hash to #/ on the first frame, BEFORE _bootstrapApp reads Uri.base.fragment (which only runs after a multi-second await _loadInitialData()). By then the fragment is gone -> parse returns null -> home. FIX: snapshot Uri.base.fragment in main() into top-level bootInitialFragment BEFORE runApp (pristine URL); _parseNoteUuidFromUrl reads the snapshot first, falls back to live Uri.base. Regression test deep_link_open_test.dart works BECAUSE flutter_test's Uri.base.fragment is empty (== the clobbered prod state), so it only passes via the snapshot path. LESSON: any Flutter-web app reading Uri.base.fragment for deep links AFTER an async boot gap must capture it in main() pre-runApp, or the default hash router clobbers it. (2) i18n: translated note_viewer (share preview), note_editor More-actions menu + hints, private-note/load-error dialogs (auth_flows). ARB +~20 keys incl {link}/{reason} placeholders. GOTCHA while editing note_editor: the top-bar LayoutBuilder has its own `l10n`; the body editor is in the OUTER build scope — used a separate `outerL10n` to avoid an undefined-name error across the two builder scopes.
- 0.1.143: i18n Phase 2/3 — Language setting in planner + portal. Both apps had the AppLocalizations delegate (0.1.140) but no in-app Language picker; added one mirroring the editor. Shared AppPreferencesCard (planner uses it) fully localized + gained an optional Language dropdown (new currentLocale + onLocaleChanged params). Per-app plumbing (planner + portal): Locale? _locale + _handleLocaleChanged + locale: on MaterialApp; AppShell onLocaleChanged field; settings_helpers _applyLocalAppSettings fires onLocaleChanged + new _setLocale (apply immediately, like theme); load_local_state + initial_data fire onLocaleChanged on boot; defaultSettings seeds locale:system. Portal uses its own settings_pages.dart (like editor) so it got a Language ListTile + _pickLocale/_localeLabel; planner uses the shared card row. Locale switch tests added for both (persisted locale=zh -> localeOf==zh, prefsLanguage==语言). TOOLCHAIN GOTCHA (cost ~30min): a killed `flutter gen-l10n` left a stale D:/Documents/Dev/flutter/bin/cache/lockfile, after which EVERY flutter command (even --version) hung silently at startup with no output. dart + git worked fine, lockfile appeared free to an exclusive-open probe, but flutter`s own lock semantics still blocked. FIX: kill all dart procs + delete bin/cache/lockfile, then run with FLUTTER_SUPPRESS_ANALYTICS=true CI=true, ONE flutter command at a time. ROOT CAUSE of the pileup: wrapping flutter in bash `timeout` orphans the dart child which keeps the lock; never `timeout`-wrap flutter — use harness background tasks and TaskStop, or let it finish.
- 0.1.144: Storage-usage card in planner + portal. Wired the shared StorageUsageCard (from editor 0.1.136) into both apps. Each app gathers its own inputs and feeds the shared widget (mirrors the editor _StorageUsageSection): added _LocalAppStore.bucketSizes() (per-bucket SharedPreferences byte sizes), _probeStorageArch() (verifyHandshake -> storage.label), _hostOf + _StorageUsageSection. Placement: planner inline as a card above Login-and-sync; portal at the top of its existing _LocalDataPage subpage. KEY GOTCHA: planner/portal HandshakeResult predated the editor`s storageLabel field AND their abstract NotechondriaClient interface did not declare verifyHandshake (only the concrete HttpNotechondriaClient had it) — so widget.client.verifyHandshake / result.storageLabel both failed to compile. Fix: add verifyHandshake to the abstract interface (+ @override on the impl) and add storageLabel to HandshakeResult (planner client.dart; portal client_base.dart), populated from parsed[storage][label]. No backend change (handshake already returns storage.label). Shared StorageUsageCard stays English (Phase 4 i18n). Verified: analyze 0 errors x4, planner+portal tests + 3 web builds pass.
- 0.1.145: MCP Phase 1 — backend API gap audit + docs/server/mcp.md fix. Audited all 41 tools in backend/mcp/tools.py against /api/v1/ routes (backend/notechondria/api_urls.py): EVERY tool operation has a REST equivalent — no gaps, no new endpoints needed. The TODO-flagged ones are all covered: note versions (notes/<id>/history|snapshot|restore/<vid>), note sessions (note-sessions/), heatmap (heatmap/), activity-week (activity/week/), calendar feeds (calendar-feeds/). Subtlety: course unsubscribe is NOT a separate path — CourseSubscribeApiView handles both post (subscribe) and delete (unsubscribe) on courses/<id>/subscribe/. Doc was badly stale beyond the flagged header: rewrote docs/server/mcp.md — auth header ApiKey nch_live_<secret> -> Bearer ntc_<secret> (verified creators/authentication.py: keyword=Bearer, API_KEY_PREFIX=ntc_), tool count 21->41 with accurate list (old list named nonexistent tools restore_note/list_blocks/whoami/complete_planner_event), test count 39->51, added a tool->endpoint coverage table + MCP-CLI parity rule. Verified: manage.py test mcp (settings_test) = 51 tests pass. Docs-only, no code change, so no frontend build. LESSON: when a TODO says "fix the stale X in doc Y", check the WHOLE doc — Y here had 4 separate staleness bugs, not just the one flagged.
- 0.1.146: MCP Phase 3 — full CLI tool parity (41/41). Ported the remaining 30 tools into cli/notechondria_mcp/tools.py so it matches backend/mcp/tools.py exactly (sorted name-set diff asserted IDENTICAL, 41=41). GAP FOUND: porting list_note_sessions revealed my 0.1.145 "no gaps" audit was wrong — NoteSessionListCreateApiView was POST-only, no REST GET to list sessions. Added a filtered GET (?note_id=, ?limit= cap 200, newest started_at first, bare list of note_session_payload) + a notes test. So the lesson: a static map-the-tools audit can miss that a "ListCreate"-named view only implements post — verify the actual HTTP methods (awk per class), do not trust the class name. Mapping subtleties captured: unsubscribe_course=DELETE courses/<id>/subscribe/ (same view as POST subscribe); empty_recycle_bin=DELETE notes/deleted/empty/; end_note_session must SEND ended_at (REST patch does not auto-stamp now like the in-backend tool does) so the CLI defaults it to datetime.now(utc).isoformat(); get_activity honors limit client-side since activity/ always returns top 10. Verified: backend manage.py test mcp notes = 117 pass; CLI python -m unittest discover tests = 20 pass. Backend+CLI+docs only, no frontend build. Updated docs/server/mcp.md (gap correction) + mcp-cli-migration.md (Phases 1-3 done).
- 0.1.147: i18n Phase 4 (part 1) — shared-widget chrome localized. Localized 5 shared widgets in notechondria_shared/lib/src/components: storage_usage_card (incl. {percent}/{size} suggestion sentences + the "X of Y used"/"Z free" quota lines), error_state (Retry), install_banner (both copy variants + Got it), onboarding_tour (Close/Skip/Back/Next/Done via existing common* keys), whats_new_overlay (title {appTitle} + Skip/Got it). ARB +~20 keys (storage*/installBanner*/whatsNewTitle/commonGotIt). For storage_usage_card I had to refactor the context-free getters _entries/_suggestions into methods taking the resolved l10n/labels (you cannot call AppLocalizations.of without a BuildContext). GOTCHA THAT FAILED THE SUITE: localizing a shared widget makes AppLocalizations.of(context) REQUIRED (it null-checks with !), so any EXISTING widget test that pumps that widget in a bare MaterialApp (no localizationsDelegates) now crashes with "Null check operator used on a null value". onboarding_tour_test.dart broke this way — fix is to add localizationsDelegates + supportedLocales to the test MaterialApp; the English assertions still pass because the default test locale is en. Lesson: when localizing a shared widget, grep its existing tests and add the delegate to their harnesses. Per-app whats_new/onboarding CONTENT registries stay English (only shared chrome localized). New shared_widgets_l10n_test proves en vs zh (存储用量/明细/重试). Verified: analyze 0 errors (shared), shared suite 38 pass, 3 smoke + 3 web builds pending in this commit prep.
- 0.1.148: i18n Phase 4 (part 2) — auth dialogs. Localized the full shared auth surface (en/zh): auth_dialogs.dart (AuthHub: Account header, both SSO descs, Casdoor/sign-up CTAs, email/password expander, login dialog incl. host subtitle + Email/Password labels + Cancel/Close/Working + the 3 phased-status lines) and casdoor_link_challenge_dialog.dart (title, signed-in-as, choose/bind/create panes + field labels + actions + 3 form-validation errors). ARB +~35 keys (auth*/link*). FRAGILITY FIXED: EmailPasswordDialog decided whether to fire the browser Save-password prompt by comparing widget.title == "Login" — that would silently break the moment the title is localized (Chinese title != "Login" -> autofill-finish never runs). Replaced with an explicit finishAutofillOnSuccess bool set by the login caller. LESSON: when localizing a widget, grep its own logic for string-equality checks against the now-translatable label (title/label ==) — those are latent bugs that i18n exposes; replace with an explicit flag/enum. Verified: analyze 0 errors (shared), shared suite 39 pass (added AuthHub zh test: 账户 / 改用邮箱 / 密码登录), 3 web builds (pending in commit prep).
- 0.1.149: i18n bug fixes — clear-all-data button + onboarding tour content. (1) Editor Settings "Clear all local data" tile + its ConfirmWithDelayDialog were hardcoded English; localized. (2) TUTORIAL NOT RESPONDING TO LANGUAGE: 0.1.147 localized the tour CHROME but each app kept a `const _kOnboardingSteps` list of hardcoded-English TourStep title/body passed into showOnboardingTour — const data cannot read AppLocalizations, so steps never changed with locale. Fix: replaced the const list with `_onboardingSteps(AppLocalizations l10n)` builder in all 3 apps onboarding.dart, called from _runOnboarding with AppLocalizations.of(context). LESSON: a `const` list of UI strings is a latent i18n hole — localizing the surrounding widget chrome does nothing if the CONTENT is const; convert const string-lists to builder functions taking l10n. ARB +~25 keys (clearAllLocalData*/tour{Editor,Planner,Portal}*). Caveat: a tour already on-screen during a LIVE language switch wont re-localize until reopened (steps built when shown) — acceptable. Verified: analyze 0 errors x4, shared 39 + 3 smoke + 3 web builds pass.
- 0.1.150: i18n — friendly localized UI-level error warnings. The frontend surfaced raw stringified exceptions to the user (most visibly the main error bar set to errors.first), so offline showed "ClientException: Failed to fetch" untranslated. Added shared friendlyError(l10n, rawError) in notechondria_shared/lib/src/utils/friendly_error.dart (exported from barrel): classifies network (Failed to fetch/ClientException/SocketException/connection refused-reset-closed/XMLHttpRequest/ERR_*) -> errorNetwork, timeout -> errorTimeout, 5xx -> errorServer; everything else PASSES THROUGH unchanged (never hide an already-human backend message like "Title is required" behind a generic one); strips the "Exception: " prefix. Wired into the main error bar of ALL 3 apps (editor build_helpers, planner+portal app_shell) + localized planner/portal error-bar Retry/Dismiss. ARB +3 keys. DESIGN NOTE: humanize at DISPLAY time (in the error-bar build, which has context), not at set time — _loadInitialData sets _errorMessage during boot where Localizations may not be ready, and display-time humanizing is idempotent + safe for already-friendly messages. Verified: friendly_error_test 6 cases en+zh, analyze 0 errors x4, shared 45 tests + 3 web builds pass. Follow-up: per-action snackbars (note save/attachment/cover) still show error.toString(); helper is now available to adopt incrementally.
- 0.1.151: Handshake exposes min_frontend_version (version-notification feature, backend half). Owner picked handshake-compare (no GitHub) + a compat floor. Added _min_frontend_version() reading env MIN_FRONTEND_VERSION (empty=no floor, default) to GET /api/v1/handshake/. The frontend (0.1.152) will compare its built _kAppVersion against the live `version` (soft "new version available/rolling out" banner) and against min_frontend_version (stronger "update required"). NEW ENV VAR: MIN_FRONTEND_VERSION (optional, backend) — leave unset for no floor. Verified: HandshakeEndpointTests 5 pass (field always present + env-override test).
- 0.1.152: Version-update notification banner (frontend half; 0.1.151 was the backend min_frontend_version field). Owner picked handshake-compare (no GitHub) + compat floor. Shared: version_status.dart (compareSemver + AppVersionStatus{upToDate,updateAvailable,deploying,unsupported} + computeVersionStatus + BackendVersionInfo) and VersionUpdateBanner (self-contained: post-first-frame check + Timer.periodic 15min probe, localized banner + Refresh=browserReload, SizedBox.shrink when current/offline; soft banners dismissible, unsupported not). Logic: backend.version > frontend -> updateAvailable (cached bundle, refresh); backend < frontend -> deploying (rollout, new bundle served before container flipped); frontend < min_frontend_version -> unsupported (floor wins); equal/incomparable -> upToDate (no noise). Per-app: HandshakeResult.minFrontendVersion parsed in each verifyHandshake; _probeBackendVersion() returns BackendVersionInfo? (null=offline); banner hosted atop each scaffold body. GOTCHAS: (1) a widget that starts a Timer.periodic in initState fails widget tests with "pending timer" unless unmounted before test end — pump SizedBox.shrink() at the end to dispose+cancel. (2) "renders nothing" cannot assert find.byType(Material) findsNothing because Scaffold itself is Material — assert the banner-specific text/icon absent instead. compareSemver treats non-numeric versions (unknown/git-abc/empty) as incomparable->0 so a dev backend never shows a spurious banner. Verified: 2 new shared tests (status + banner en/zh/offline/unsupported), analyze 0 errors x4, shared suite + smoke/locale + 3 web builds pass.
- 0.1.153: "Work offline" escape on the connection-error bar. User: when backend unreachable, the "Couldn\047t reach the server" bar (friendlyError, 0.1.150) only offered Retry and kept popping; they wanted to suppress it and run purely on local storage. Added a "Work offline" TextButton to the error bar in all 3 apps (editor build_helpers, planner+portal app_shell) that calls the EXISTING _setOfflineMode(true) — persists offline_mode, re-runs _loadInitialData whose offline branch renders from local cache AND sets _errorMessage=null (bar disappears), and future boots skip remote fetches. Guarded with `if (_localSettings[offline_mode] != true)` so it only shows when online. Path back online = Settings > Backend offline toggle (existing). ARB +1 (errorWorkOffline en/zh). CONTEXT: this was prompted alongside a backend crash report — that crash was a Postgres connection TIMEOUT during migrate (DB addon unreachable) on the deployed 0.1.150 image, an infra issue, NOT code; confirmed no new ports opened (backend still EXPOSE 8000 only; version feature deliberately has no GitHub polling). Verified: analyze 0 errors x4, shared+3 smoke + 3 web builds pass.
- 0.1.154: Portal — editable API URL (signed-out fix) + front/course i18n. BUG: portal had no way for a signed-out user to edit the backend API URL. The editable field + key-rotate lived only on _ApiSettingsPage, reached from the SIGNED-IN account section (settings_build.dart); signed-out users saw the Backend page showing the URL read-only with "edit it on the API settings page" — unreachable. Catch-22. FIX: replaced the read-only "Backend endpoint" display in _BackendSettingsPage (always reachable) with the editable API base URL TextField (controller p._apiBaseController, enabled !p._isAuthenticated, onSubmitted -> p._autoSavePreferences) — same widget _ApiSettingsPage uses, matching editor/planner. LESSON: when a setting is gated behind auth but is REQUIRED to authenticate (API URL, server selection), it must be reachable signed-out — check the signed-out menu path. i18n: localized portal front.dart (hero/greeting/section headers/heatmap legend/empty state) + course.dart (create-course dialog, module view objectives/assignments/discussion, course view subscribe/modules/note-count/discussion, course-list label, discussion board load-more). ARB +~30 keys (front*/course*), reused common*/category*/note*. Portal i18n still incomplete (activity/learner/settings/dialogs) — TODO Phase 3 in progress. Verified: analyze 0 errors x4, shared 59 + 3 smoke + 3 web builds pass.
- 0.1.155: Portal i18n Phase 3 cont. — learner notes feed + note-metadata dialog (en/zh). learner.dart reused the editor`s existing feed*/common*/note* keys heavily (composer menu, search hints, unsynced-drafts card, headers/empty states, FAB tooltips, note-card menu, load-more) + a few portal-specific (feedSearchCloud/feedSyncToCloud/feedLoadNotes/feedEmptyCloudSynced/feedEmptyLocalLogin/feedCourseMetaHint/feedBadgePublic/Private). note_metadata_dialog.dart got noteMeta* keys (cover section, Note details, course/section/description fields, Public note + help, Version history + empty, Restore/Cancel/Save) — named noteMeta* so the EDITOR`s equivalent note_metadata.dart can share them later. ARB +~30 keys. Left as English by design: data-default note titles (onCreateNote title: Untitled — a stored value, not chrome), XTypeGroup file-picker labels, log lines. Verified: analyze 0 errors (shared+portal), portal smoke + web build pass. Remaining portal: learner_note_editor (block toolbar), activity/activity_week (event/calendar dialogs), settings chrome.
- 0.1.156: Portal i18n Phase 3 cont. — block note editor + activity/calendar (en/zh). learner_note_editor.dart (block-type menu, formatting toolbar, hints, editor-mode dropdown, _SaveStatus), activity.dart (sign-in prompt, empty states, week nav, FAB menu+hint), activity_week.dart (Week calendar label+nav, New-event dialog, Subscribe-to-calendar dialog). ARB +~45 keys (editor*/activity*/commonLoading). editor* named generically so the EDITOR app block editor can share later. Reused common*/note*/course*. Left English by design: data-default note title (onCreateNote), XTypeGroup file-picker labels (OS chrome), short technical block-arg labels (Language/URL), log lines. PATTERN for these mass-translation rounds: build(context) methods get a `final l10n = AppLocalizations.of(context);` local; deeply-nested const widgets get de-consted + inline AppLocalizations.of(context); each Edit triggers transient "getter not defined" diagnostics until the final gen-l10n — expected, dont chase them per-edit, regenerate once at the end. Verified: analyze 0 errors x4, shared 59 + portal smoke + web build pass. Remaining portal: settings*.dart chrome only.
- 0.1.157: Portal i18n — settings navigation chrome (en/zh). Localized the settings menu tiles (settings.dart: Portal preferences/View tutorial/Backend/Local data/Recycle bin; settings_build.dart account section: Personal information/Sign in & security/API settings/Connected accounts), all 7 subpage AppBar titles (settings_pages.dart), and the Portal-preferences rows (Default editor mode/Theme preset/Theme mode + immediate-save caption). REUSED the editor settings* keys from 0.1.140 heavily; added only settingsPortalPreferences/settingsConnectedAccounts + 4 subtitle keys. GOTCHA I hit: tried to preserve the old caption string with `if (false) const _SettingsCaption(...)` — that creates an analyzer "Dead code" warning AND is ugly; just DELETE the replaced string, dont stash it behind if(false). Verified: analyze 0 errors (shared+portal), portal smoke + web build pass. FINAL remaining i18n: deep settings subpage BODY strings (personal-info form fields, settings_sections API-key copy, backend/local-data captions, recycle-bin dialog, Casdoor copy) + shared mcp_skill_section.dart. Portal screens + settings navigation fully localized across 0.1.154-0.1.157.

# Ubuntu Jenkins installer verification

- Startup failure follow-up: the sudo host generator created `secrets/` as
  root, preventing the user-run Jenkins service from writing its master key.
  The generator now explicitly owns both bootstrap directories as the service
  user with mode 0700. Retry clears systemd's failed-start counter and reports
  a failed service immediately. Actual sudo rerun remains user-operated.
- Home scaffold: `bash ~/scripts/install-jenkins.sh` invokes the versioned
  installer in `deployment/jenkins/`; fresh and repeated installs preserve data.
- Native ARM64 Docker base image manifest checked for Flutter stable.
- Jenkins binds loopback, provisions an authenticated local-snapshot pipeline,
  and retains database backups outside the workspace. FRP is configured later.
- Backend and frontend tests are sequential and gate deployment. Frontend Docker
  contexts include `notechondria_shared`, images are app-specific, and gateway
  routes must return HTTP success before the pipeline reports success.
- Installer syntax, source snapshot behavior, credential redaction, generated
  host configuration, and Compose validation are checked separately from a real
  sudo installation and a Jenkins-triggered deployment.

- 0.1.159: Docker frontend builds FIXED (broken ~80 versions) + agent remote-test harness + Rounds A-E plan. ROOT CAUSE: 6a62288c (2026-04-15) made all 3 apps depend on `path: ../notechondria_shared`, but Dockerfiles/compose kept build context = the app dir, so in-image `flutter pub get` could never resolve the shared package; no Docker file changed after 2026-04-09. FIX: context is now `frontend/` (root compose `context: ./frontend` + `dockerfile: <app>_app/Dockerfile`; app-local compose `context: ..`); Dockerfiles copy `notechondria_shared/` to `/notechondria_shared` so the relative dep resolves from `/app`, app sources from `<app>_app/`, and the nginx-template COPY gained the app prefix. `frontend/.dockerignore` already existed and covers the wider context. LESSON: when a path dependency is added to any Dockerized component, grep every Dockerfile/compose whose build context excludes the dep's directory — CI (Pages) building from repo root masked this for months. Harness runbook: docs/testing/agent_remote_testing.md (port map for THIS host — 80/443/6000-6099/7000/7500/8000/9443/10080/10443 busy; 8080/9060/9032 free, verified 2026-07-07). Verified this round: backend 189 tests OK in-container under settings_test (`docker compose run --rm --no-deps -e DJANGO_SETTINGS_MODULE=notechondria.settings_test --entrypoint "" app python manage.py test`); full-stack `docker compose up --build -d` from the fixed contexts + gateway probes. Host reality: no Flutter SDK, python3 is 3.14 (backend targets 3.11 image) — Docker is the ONLY verification path here.
- 0.1.160: MCP agent enablement + the host-crash lesson. CRASHED THE DEV HOST mid-round: `docker compose up --build -d` = 3 parallel Flutter builds + 7 services on a 2-core/3.3GiB box shared with 4 other stacks -> OOM. New standing rules in docs/AGENTS.md "Host resource budget" (measure free RAM first; <=70% of remaining; --memory caps; timeout wraps; kill after 5 silent minutes; sequential heavy jobs; stated fallback). Runtime `up -d --no-build` from existing images is CHEAP (~0.1GiB) — it was the builds that killed it; also `docker builder prune -af` freed 18GB disk. BUGS: (1) gateway nginx had no /mcp/ location -> MCP 404 through the canonical entry while :9060 served it (why "is MCP running?" was unanswerable); any reverse proxy needs the /mcp/ block. (2) backend MCP _create/_update_event bypassed normalize_planner_event_window (REST applies it) -> divergent stored rows + responses; fixed with refresh_from_db()+normalize; update_event also lacked REST's reopen (is_completed:false must clear completed_at). (3) create_event schema said starts_at is "ISO time (HH:MM:SS)" but the field is a DateTimeField — misleading schemas are bugs, agents follow them literally. NEW: seed_agent_user (DEBUG/ALLOW_AGENT_SEED=1-guarded, prints NOTECHONDRIA_API_KEY=... last line); baseline initialize instructions (backend/mcp/instructions.py ≡ cli copy, user skill.md appended); planner-cluster description/schema rewrite BOTH servers; REST planner-events GET include_completed/limit (opt-in, defaults unchanged); get_activity_week days={3,7,30}; `notechondria-mcp batch` JSONL runner (continues past per-item errors, exit 0 iff all ok). Verified: backend 192 OK in 768MiB-capped container; cli 23 OK; live gateway MCP 41 tools + normalized create + days=3 + batch run exit 0. NOT run (budget): flutter frontend_test stages — frontend untouched.
- 0.1.161: Pages CI split + no-local-containers rule. The 0.1.160 push failed CI: docs/SUMMARY.md was missing versions/0.1.160.md (and 0.1.158/0.1.159 — the check only trips on the CURRENT VERSION, so earlier drift hid) and the docs build living inside frontend-pages.yml took the app deploy down with it. RULE: every round that adds docs/versions/<v>.md MUST add the SUMMARY.md entry in the same commit (the version doc is not deployed otherwise; the docs leg hard-fails). SPLIT: docs-pages.yml (mdBook + drift check -> gh-pages docs/ via destination_dir, keep_files) vs frontend-pages.yml (apps only); both share concurrency group gh-pages-publish so branch pushes can't race — keep_files:true is what makes disjoint-subtree publishing safe. NEW backend-tests.yml: Django suite (py3.11, settings_test) + cli unittest on push to backend/**|cli/**. OWNER RULE (docs/AGENTS.md "Deployment topology & no-local-containers rule"): NEVER create local containers for this project on <16GB machines; frontend=GitHub Pages, backend=Northflank on commit; local stack/images/volume removed from the dev host; pre-push local verification = cli unittest + static checks only, everything else is CI-proven after the owner pushes; agent_remote_testing.md rewritten CI-first. Verified locally: cli 23 OK, workflows YAML-parse. NOT run locally (by rule): Django/Flutter/mdBook — CI proves them on next push.
- 0.1.162: Offline activities + month grid + observability fixes, authored WITHOUT a local Flutter toolchain (CI proves; bracket-balance script was the only local syntax check — avoid new l10n keys in such rounds since gen-l10n can't run: the month grid uses locale-neutral "+N" and reuses commonClose/_formatWeekDay). ROTATION "failure": deployed backend is healthy (probed: bogus JWT -> shaped 401 "JWT verification failed... sign in again"); the real story is an EXPIRED Casdoor session on a cache-rendered app — the bug was observability: (a) shared decode() threw bare unshaped errors on empty-body >=400 with NO debug snapshot (invisible failure path, now records + shapes), (b) rotate callbacks logged nothing (now §1.7 entries Portal.UI|Editor.UI/api_key.rotate on success+failure, rethrow keeps the SnackBar). DEBUG LOG: entries stored newest-first + ListView reverse:true = latest at bottom + auto-pin (chat UX) — don't reorder storage, callers (copy/persist) depend on newest-first. OFFLINE EVENTS (portal): local_events store; _localWeekPayload mirrors calendar_week_payload shape so widgets need no special-casing; merge into server payload keeps signed-out events visible after sign-in; local ids are strings 'local-<µs>' — NEVER cast event ids to int in shared surfaces (vertical board was safe; toggle branches on is_local/'local-' prefix). Activity sign-in prompt gate removed. MONTH VIEW: rangeDays==30 renders _MonthCalendarGrid (weeks x 7 cells, prioritized chips: open plans by weight desc/start asc, completed last dimmed, +N overflow dialog; cell tap = create at noon); zoom hidden in month mode; rolling 30-day window laid out on weekday columns with leading/trailing blank cells (not calendar-month aligned — matches the backend window semantics). Whats-new: 2 portal entries added same-commit per convention.
- 0.1.163: drag-to-draw events + heatmap auto-fit + Casdoor avatar fallback (portal frontend + shared backend; no local Flutter/containers — CI proves; py_compile + bracket-balance were the local checks). DRAG-DRAW: hour-grid create is now onVerticalDrag (was long-press) and USES the drawn end (was discarded → always 1h); onCreatePlannerEvent gained a named-optional `endsAt` (named so existing 4-arg callers/FAB compile unchanged), plumbed to cloud+local create; vertical drag wins the arena over the parent scroll so scroll via wheel/scrollbar/label-column; outer horizontal drag still nav-weeks (different axis, coexists). HEATMAP: was ~53 weeks of fixed 13px cells in a horizontal scroll → overflow mobile / half-empty desktop; now LayoutBuilder trims to most-recent weeks that fit + scales cell 9–16px to span width. AVATAR ROOT CAUSES: (1) CASDOOR_CLAIM_AVATAR default was "avatar" (Casdoor custom token field, opt-in) — standard OIDC is "picture"; changed default to "avatar,picture" (_claim_str takes first non-empty) so avatars resolve regardless of token-format config. (2) backend image_url = avatar_url or local → once Casdoor avatar set, local upload URL never sent, no fallback when Casdoor img fails; added image_upload_url (always the local upload) to BOTH auth_payload and SettingsSerializer.to_representation (+declared field), image_url unchanged for compat. (3) portal avatar widget _RemoteMedia/_RemoteAvatar gained fallbackUrl: Casdoor avatar_url primary → on empty/onError use image_upload_url → initials. Editor/planner get backend fixes free; their frontend on-error fallback is a noted follow-up (not a regression). Probed deployed acct (ntc_ key): avatar_url/image_url already resolve to Casdoor avatar — confirms sync path; fix hardens source+fallback. Tests: CasdoorAvatarClaimSyncTests (avatar>picture precedence, picture-when-no-avatar, image_upload_url in settings payload). GOTCHA for future: settings GET = SettingsSerializer(creator).data with request in context; adding a payload key is safe (no exact-shape assertions in creators/notes tests). New env: CASDOOR_CLAIM_AVATAR default avatar→avatar,picture.
- 0.1.203: index cache extracted (L2A2-5), the first "Do first" item of the section A hardening round in next_phase.md. PURE REFACTOR, no behaviour change: moved the in-memory index cache out of `notechondria_shared/lib/src/local_folder/local_folder_controller.dart` into a new `FolderIndexCache` in `lf/folder_index_cache.dart` — the index state (`_index`, unverified set, scan-time change log, flush timer + dirty flag, scan progress) and its methods (`setIndex`, `scan`, the `_scanner` factory, `isUnverified`, `updateIndex`, coalesced `_scheduleFlush`, `flushIndex`). PATTERN: controller-free like `folder_index.dart`; the cache reads the controller's LIVE folder/record/lockName/`active` through accessor callbacks (`folder: () => _folder` etc.) because those change over the controller's lifetime — do NOT pass them by value — mirroring how `FolderScanner` already takes its collaborators; `onProgress`/`onIndexChanged` are both `notifyListeners` tear-offs. Controller keeps thin `index`/`progress`/`isUnverified`/`updateIndex`/`flushIndex`/`rescan` delegators so transport/router `RouteContext`/handlers/tests are untouched. GOTCHA: `kIndexFlushDelay` moved to the cache file but `test/local_folder/index_persist_test.dart` imports it via a DIRECT `import '.../local_folder_controller.dart'` (not the barrel, whose `show` clause never listed it) — re-exported it from the controller file (`export 'folder_index_cache.dart' show FolderIndexCache, kIndexFlushDelay;`) so the test still resolves. GOTCHA: `StorageModeRecord` lives in `local_folder_boot.dart`, NOT `storage_mode_client.dart`. Controller 892→788 lines (back under the 1.6 cap). Local checks only (no Flutter SDK here): bracket-balance on both changed files (balanced), grep for stale `_setIndex`/`_scheduleFlush`/`._scan`/`._scanner`/`._unverified`/`._scanLog`/`._indexDirty`/`._flushTimer` across `frontend/` (none outside the new file), and confirmed every test uses only the preserved public surface. NOT run locally: `flutter analyze` + `flutter test test/local_folder/` (shared) + the three smoke tests + Chromium OPFS/timing — CI's `frontend-pages` and the shared `local_folder` step prove them. `backend-tests` does not run (no backend/cli change).

## 2026-10-30 — local full-stack Jenkins repair

- Found two controllers (:8080 systemd, :8081 Docker), separate credentials,
  and mismatched generated deployment env files. Root causes: unsandboxed
  native pipeline, inaccessible old workspace, omitted shared API fixtures in
  backend image, contract test depending on unset Casdoor configuration, and
  backend Compose dropping integration env variables.
- Created private ignored mode-0600 root `local.env` from the existing Docker
  deployment credentials plus prod.env Casdoor/GitHub integration settings.
  Updated host and Docker-agent private sources; retained PostgreSQL and media
  volumes. Production database/R2 were not used for local migrations/storage.
- Native Jenkins build #6 SUCCESS: 281 backend tests, all three smoke suites,
  358 shared local-folder tests, backup, sequential full-stack builds and
  deployment, HTTP/compiled asset checks, and configured Casdoor response.
  All seven application containers healthy. Logs: `logs/jenkins-build-6.log`;
  backup: `/var/lib/jenkins/backups/notechondria/`.
- Casdoor discovery HTTP 200; running backend GitHub sync key parses as PEM.
  All three served bundles have dominant version 0.1.203 and local API URL.
- Checked all shell syntax, changed Python compilation, all app/backend Compose
  models, git diff whitespace, private env ignore/mode, and existing mounts.
- Not tested: browser login/callback allowlist, per-user GitHub installation
  and push, AI calls (missing API key), outbound email (missing SMTP), R2
  (local volumes used). Docker Jenkins admin API unavailable with known
  credentials: its SCM job remains unchanged until owner pushes fixes or
  supplies its separate admin credentials. No push performed.
- VERSION unchanged: deployment tooling and deterministic test setup only;
  no product API or frontend behavior change beyond build packaging.

### 2026-10-30 — Docker Jenkins credential follow-up

- Owner-supplied admin credential authenticated to Docker Jenkins :8081;
  neither supplied credential authenticated to system Jenkins :8080, and the
  supplied soragoto credential was rejected by both. No password committed.
- Replaced the Docker SCM job with the same sandboxed local pipeline on
  `local-docker`, staging a sanitized Git source snapshot outside its build
  workspace. Added `configure_docker_job.py` to reproduce this setup and keep
  credential input in an environment variable. Restoring SCM mode remains an
  explicit owner choice; empty LOCAL_SOURCE_DIR checks out GitHub main.
- Resolved copied-source Git ownership check and imported the existing capped
  Buildx worker configuration into the agent. Docker build #12 SUCCESS:
  backend/frontend test gates, backup, full-stack deployment, route/assets and
  Casdoor checks; all seven containers healthy. Persistent log:
  `logs/jenkins-docker-build-12.log`. This resolves the earlier Docker admin
  access limitation; optional AI/SMTP credentials and browser authorization
  checks remain as documented.
- Python compilation and git diff whitespace checks passed. Local commit only.

### 2026-10-30 — restore GitHub SCM and webhook deployment

- Owner corrected the source topology: locally hosted Jenkins must pull GitHub
  main on push webhooks; only deployment env belongs on the local agent.
- Removed LOCAL_SOURCE_DIR from Jenkinsfile, require remote `checkout scm`,
  and select `local-docker`. Restored Docker and system job definitions and
  native startup bootstrap to SCM so restart cannot restore snapshot mode.
- Replaced the snapshot configuration helper with an SCM-only job helper;
  retained existing GitHub push triggers and private agent env. Updated the
  runbook, README, project overview, and agent convention accordingly.
- Added checked-out GIT_COMMIT to backend build/runtime provenance so the
  deployed handshake can be compared to the pushed revision.
- Jenkins's server-side pipeline validator passed. Changed Python compilation,
  all deployment shell syntax, backend Compose model and whitespace checks
  passed. Push/webhook deployment outcome is recorded below after execution.

- Pushed source fix 2f8dc048 to GitHub main. The public webhook reached
  https://jenkins.trance-0.com/github-webhook/ and Jenkins logged its receipt.
  Because the previous run had no SCM checkout state, seeded the restored SCM
  job with remote build #13; both controller Jenkinsfile and agent workspace
  checked out 2f8dc048 from GitHub. Backend 281, editor smoke, and shared 358
  tests passed; GitHub backend-tests also passed. A documentation push after
  this baseline is used to verify automatic scheduling, independently of a
  manual Build Now action.

- Restored SCM build #13 completed SUCCESS, including all test, backup,
  deployment, and HTTP gates. The remaining provenance check found that an
  explicit checkout step returns GIT_COMMIT without automatically exporting
  it; Jenkinsfile now assigns the returned revision to env.GIT_COMMIT.
  The follow-up push tests webhook scheduling after the successful SCM baseline.

- Final remote webhook verification: Docker Jenkins build #14 was started by
  GitHub push by Trance-0, checked out 2e0ba01e95e06b041ecc407c6061e08eab1bc028,
  and completed SUCCESS. All test, backup, full-stack deployment and HTTP/
  compiled-assets/Casdoor gates passed. All seven application containers are
  healthy. /api/v1/handshake/ reports that exact commit with target jenkins.
  Persistent logs: logs/jenkins-remote-build-13.log and -14.log. GitHub
  backend-tests and frontend-pages passed for source fix 2f8dc048; docs-pages
  passed for 2e0ba01e. No local source is used by the active job.

### 2026-10-30 — production asset retrieval and migration preparation

- Owner requested R2 retrieval using prod.env and remote-to-local DB sync
  before Northflank shutdown. Verified current named volumes and resource
  headroom, then saved the original local DB custom dump and media/static
  tar archives. pg_restore --list validates the DB archive; checksums retained.
- Read-only R2 retrieval: 1,014 objects / 56,379,831 bytes, including 624 media
  and 390 static objects. Every download verified against source size/ETag;
  every imported file SHA-256 verified inside the volume; all 624 media files
  returned the same bytes through http://127.0.0.1:9060/media/ URLs.
- Retrieval files are private; served asset copies use readable file modes.
  No source bucket objects were changed/deleted and no production service was
  stopped. Local DB remains unchanged (1 user, 0 notes); local storage uses
  Docker volumes, without a runtime dependency on production R2.
- Remote DB address in prod.env resolves but TCP 5432 repeatedly times out.
  Asked for public endpoint/port, authorized tunnel/API access, or production
  dump. Full database sync and cutover remain pending; no complete migration
  claim. Evidence in ignored logs/migration/latest-run and local-before/.
- Re-ran deployment route/asset/Casdoor checks successfully. Updated the
  migration runbook with staging restore, provenance, final delta and rollback
  requirements. No application code changed; no build needed for these docs.

### 2026-10-30 — software versions in Docker deployment identity

- Root cause: frontend image names used BUILD_NUMBER alone; copying an env
  source skipped backend/nginx version defaults and allowed latest fallbacks.
- Prepare-env now always stamps APP_VERSION, image tags and deployment tag
  after the private env copy. Built app/backend/nginx/test images use
  v<VERSION>-jenkins.<BUILD_NUMBER>; all seven container names include VERSION
  and carry org.opencontainers.image.version. Base PostgreSQL and gateway
  images retain their upstream versions. No software VERSION bump: packaging
  identity correction only.
- Compose projects/service aliases/named volumes remain stable. Verified the
  rendered models preserve notechondria_postgres-data, all generated names
  match VERSION, and private DB/Casdoor/GitHub settings survive env stamping.
- All deployment shell syntax and git diff checks passed. Remote Jenkins
  deployment verification follows the push; no local source pipeline used.

### 2026-11-01 — production database imported locally

- Owner supplied reachable Northflank external PostgreSQL TLS port 27903.
  Refreshed inventory/resources; guarded both Jenkins deployment jobs and took
  fresh local DB/media/static backups before changing the target.
- Source PostgreSQL 18.4: read-only exported transaction snapshot, pg_dump18
  custom archive, all 32 table fingerprints and sequence states recorded.
  Restored into isolated staging on local PostgreSQL 15.19. Excluded only
  provider monitoring extensions/pooler metadata and unsupported session
  transaction_timeout default. Transactional restore succeeded; 779 rows,
  all table fingerprints/sequences matched; all constraints validated.
- Django checks/migration check passed. Eight file references found locally.
  Switched staging into local notechondria via transactional DB rename;
  previous local DB retained as notechondria_local_before_20261101. Existing
  named DB/media volumes and remote-built app image retained.
- Set local signing key to production's and blanked bootstrap admin password
  in local.env and both private Jenkins sources to preserve imported hashes.
  Post-startup exact table/sequence comparison still passes. Both user scopes'
  authenticated application reads passed; imported DRF token returned HTTP200
  through actual gateway. Existing api-key.env value is already rejected on
  source (401) and target (401); did not rotate it.
- Verified source R2 delta: no object changes; 624 media HTTP checksums pass.
  Local app/API/three frontend/compiled asset/Casdoor checks pass. Both Jenkins
  jobs restored to their prior enabled state, with GitHub SCM unchanged.
- Private logs/dumps/scripts/reports: logs/migration/20261102T071931Z/ (UTC).
  No production writes, source shutdown, public DNS/tunnel change, or code
  deployment. Source remains live; repeat final snapshot after quiescing
  writes before retiring Northflank. Updated migration docs and overviews.

### 2026-11-03 — host-bound persistent storage contract

- Owner requires Jenkins/Notechondria stacks to be disposable, with durable
  state under Documents/DockerVolumes in the existing stack/volume layout.
- Paused deployment jobs, captured configs/state, dumped every Notechondria
  DB, then stopped writers and cold-copied controller/agent/secondary homes,
  workspaces and PostgreSQL/media/static volumes. Manifests matched hashes,
  uid/gid/modes/symlinks; ZIP archives passed integrity checks using the
  existing stack_volume_timestamp.zip schema. Old volumes retained.
- Migrated app file logs, private env, backups and gateway configuration too;
  removed gateway dependence on build workspace files. Docker client config
  is now in persistent agent_home, with same-path DockerVolumes workspace.
- Added reproducible pinned controller/agent recipe and explicit bind-backed
  named volumes. Alternate root Compose target uses separate host-backed data
  folders. Documented this persistent rule in docs/AGENTS.md and runbooks.
- Tested actual compose down --volumes/up for controller, backend and gateway.
  Jenkins histories/credentials/jobs retained, agent reconnected. All 32 tables
  and 779 rows plus all databases matched; route/compiled asset/Casdoor checks
  passed. Private evidence under DockerVolumes/jenkins/migration_state/.
- Remote Jenkins validation and webhook rollout follow the configuration push;
  no product VERSION bump for storage-only packaging changes.
- Remote webhook build #18 completed SUCCESS from pushed 45c58f81 on the new
  DockerVolumes workspace. Backend 281 tests, frontend/shared suites, persistent
  PostgreSQL backup, full-stack rollout and health checks passed. All 32 table
  fingerprints/779 rows still match, and all 624 production media HTTP
  checksums pass. Legacy launch scaffold now points to the persistent recovery
  configuration rather than starting an unrelated disposable DinD container.
