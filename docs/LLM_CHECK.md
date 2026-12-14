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
- Confirm the project agent guides were updated when the round materially changed architecture, product scope, or the prompt recipe needed to recreate the project.
- Confirm CI files and scripts agree on invocation syntax and environment variable names.
- Confirm UI strings are plain, intentional, and free of mojibake or placeholder artifacts.
- Confirm `.gitignore` ignores local junk without hiding required tracked source files.
- Confirm no unrelated user changes were reverted.
- Confirm every host port assignment was explicitly verified for the target machine instead of assuming a common port is available; you have no knowledge of host port availability until it is checked.

## Release verification

Earlier [product checks through 0.1.202](history/verification-through-0.1.202.md)
are preserved separately. The Jenkins recovery notes below record prior runs.
Use the [release guide](deployment/release.md) for the current procedure.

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

## 0.1.204 — knowledge library, portable data and stable releases

- Based the changes on origin/main at `28d19926` in a separate worktree.
  Kept the original local checkout and its deployment edits intact.
- Removed Activity navigation and passive study writes. Reused the same
  feed, reader, topic, bookmark and history code across the apps. Preserved
  legacy data and the installed Library URL. Reviewed authored file lengths.
- Jenkins `notechondria-verify` build 29 passed 303 Django, 31 CLI, 494 shared,
  11 Chromium storage, 43 Editor, 21 Library and 32 Portal tests. Its new
  onboarding probe incorrectly expected an online tour during offline startup.
- Build 30 used the same build's synthetic API contract responses for online
  first run. All three tours passed at 320 px. At 360 px Chromium saved a
  bookmark, opened a note from Topics and edited reading history without
  removing the bookmark. Desktop Chinese dark mode, localized loader failure,
  website packaging, five release guard tests and documentation build passed.
- Build 31 regenerated localizations and matched the four lockfiles. Build
  32 passed 19 targeted checks for file types, authorization, templates and
  library behavior. The release gate runs the complete suites on the final
  committed SHA. Use its archived revision, checksums and screenshots for
  final results, then verify the GitHub webhook and deployed applications.
- No real user data, user-owned GitHub installation, store signing or physical
  phone was used. The Chromium storage tests use OPFS. Native file pickers
  and the external provider consent screens still need interactive validation.
  Direct folder-to-GitHub synchronization is deferred.
