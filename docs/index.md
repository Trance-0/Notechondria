# Notechondria engineering guide

Read the [user guide](readme.md), [project rules](AGENTS.md) and
[frontend rules](https://github.com/Trance-0/Notechondria/blob/main/frontend/AGENTS.md)
before changing this project. The root `AGENTS.md/` submodule holds the
cross-project instructions. Record project-specific decisions in this repository.

## Product and boundaries

- The product is a knowledge base. Prioritize reading, writing, automatic
  grouping, retrieval and data portability. Keep historical planner data
  readable. Avoid reviving task tracking or passive activity collection.
- The three apps keep their own storage namespaces and launch paths. Put
  common flows in `frontend/notechondria_shared`. [Library](client/planner_app.md)
  retains its original `planner_app` and `/planner/` identifiers.
- Distinguish [cloud account backups](integrations/github-sync.md),
  [structured course source](integrations/course-repo-format.md) and
  [device and folder archives](export_format_v1.md). Folder mode is an
  in-page backend. Direct folder Git sync and local GitHub tokens are deferred.
- Keep changes small and reusable. Stay under 1,000 lines per file. Generated
  Dart localizations belong in build output. Change the English and Chinese
  ARB files together and regenerate the shared package before dependent builds.

## Code map

| Area | Starting points |
| --- | --- |
| Reading | `frontend/notechondria_shared/lib/src/knowledge/` and `components/knowledge_reader.dart` |
| App wiring | Each app's `lib/app_shell.dart`, `lib/core/` and `lib/modules/` |
| Local folder | [Browser storage and recovery](development/local_folder_mode.md) and `lib/src/local_folder/` |
| Backend | [Django](server/backend.md), [identity](server/creators.md), [notes](server/notes.md) and [API contract](api/backend_api_spec.md) |
| Course files | `backend/courses/course_package.py`, `course_repo.py` and `git_service.py` |
| MCP | [Backend and CLI](server/mcp.md). Keep tool names, input schemas and permissions aligned. |
| Delivery | [Release process](deployment/release.md) and [Jenkins deployment](deployment/deploy.md) |

Django targets Python 3.11. Keep vendor clients lazy and keep heavyweight ML
dependencies out of the web service. Tests use `notechondria.settings_test`
with an isolated database and media directory.

## Change and release

1. Review the [open issues](https://github.com/Trance-0/Notechondria/issues),
   affected code and existing changes. Protect personal files and dirty checkouts.
2. Update `VERSION`, CLI package version, release notes and `SUMMARY.md` for
   product changes. Keep project guides synchronized with the shipped UI.
3. Run tests on Jenkins. Measure available host capacity, enforce container limits
   and run expensive stages sequentially. Verify the app itself in Chromium.
   Keep credentials and production data out of candidate builds.
4. Keep `main` as the only remote branch used for code changes. A candidate
   requires successful Jenkins results for the exact commit and approval for a
   stable release. Verify the published bytes, production handshake and main
   webhook. Record evidence in `LLM_CHECK.md`.

Keep historical evidence in [the verification log](LLM_CHECK.md). For unfinished
work use [the issue tracker](TODO.md).
