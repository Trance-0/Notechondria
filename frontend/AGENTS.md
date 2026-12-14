# Frontend AGENTS.md - Split App Development Guide

This directory contains the three standalone Notechondria frontend apps.

## Current shape

- `editor_app/` — offline-first note editor
- `planner_app/` — knowledge library and course collections
- `portal_app/` — discovery, reading and public courses
- `notechondria_shared/` — shared UI primitives consumed by all three
  apps via `path: ../notechondria_shared`. Owns the sidebar row,
  splash, error-state, debug card, auth-dialog stack, app-preferences
  rows, and the cross-cutting `ActionFeedback` / `ApiDebugSnapshot`
  models + `showBlurDialog` / `formatCompactTimestamp` helpers.
  Since 0.1.198 it also owns startup resilience: `runGuardedApp`, the
  `StartupRequestBudget` (10s-bounded startup requests), `LoadErrorBanner`,
  and `StartupFailureView`. Any new startup network call must run inside
  the app's startup budget (`core/bootstrap.dart`).
  Since 0.1.200 it also holds the in-page local folder backend
  (`src/local_folder/`, design `docs/development/local_folder_mode.md`):
  transport, router, handlers, and the sign-in option, status card, and
  reconnect view. The editor shows the option since 0.1.201 (Phase 2),
  the planner and portal since 0.1.202 (Phase 3).
- `README.md` — concise human overview

## Product and maintenance

- Use the shared reading feed, topics, history, bookmark controls and reader
  across apps. `editor_app` owns composing and editing. `portal_app` is the
  public discovery entry point. `planner_app` retains its installed path and
  storage namespace and presents the library. Preserve existing user files.
- Keep interactions accessible on narrow screens, in dark mode, at larger
  text scales and in both English and Chinese. Localize shared controls in
  `notechondria_shared/lib/l10n/`. Generate localization files before building
  dependent apps. Never hand edit generated code.
- Keep app code small and shared code reusable. Keep files under 1,000 lines.
  Avoid duplicated implementations, extra dependencies and broad rewrites.
- Keep offline drafts, cloud accounts and local folders isolated. No Activity
  dashboard or time tracking. Record only deliberate opens in reading history
  and allow clearing history independently of bookmarks.
- Keep folder data portable through structured previews and .nchron
  archives. Exclude secrets and unrelated files. Use the existing GitHub App
  for cloud course binding only. Defer direct folder Git access.
- Use `showCopyableSnackBar` or `FeedbackText` for feedback. See
  `docs/AGENTS.md` for diagnostics, storage and release rules.
- Run all suites and browser probes on Jenkins. Include new regression tests
  in the appropriate package. Verify a real release build at its subpath
  before promotion. Main is a candidate, releases are explicit.
