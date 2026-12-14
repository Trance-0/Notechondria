# Local folder storage mode handoff

This is a historical record of the 0.1.202 handoff at `5efd96ff`.
For current behavior, see [folder design](../local_folder_mode.md),
[revision log](revision_log.md) and [deferred findings](deferred.md).
The project rules in `docs/AGENTS.md` govern verification and releases.
Run tests on Jenkins and publish only verified stable releases.

## Status at 0.1.202

- Repo `github.com/Trance-0/Notechondria`, branch `main`. CI
  (`backend-tests`, `frontend-pages`, `docs-pages`) is green at 0.1.202.
  GitHub Pages serves 0.1.202 for the editor, planner, and portal, and
  the backend handshake reports 0.1.202.
- Done (`implementation_plan.md` 9.1): Phase 1, the foundation, in
  0.1.200 with the option hidden; Phase 2 in 0.1.201, where the editor
  shows "Use a local folder (no account)"; Phase 3 in 0.1.202, where the
  planner and portal show it too.
- Folder mode runs on desktop Chrome and Edge over https or
  `http://127.0.0.1`; Firefox, Safari, mobile, and plain http show the
  option disabled with the reason.
  - Editor: notes, courses, trash with the empty-trash cascade,
    attachments, covers, avatar, history and snapshots, study sessions,
    search (the `note_search_score` port), front page, heatmap, settings.
  - Planner: the note and course routes, plus events with recurrence,
    deadlines, the week view, and calendar feeds (`.ics` import; URL
    subscribe with the CORS fallback message). At connect it pushes
    browser-local courses, events, and feeds into the folder with the
    `client_local_id` upsert.
  - Portal: front page, notes, courses, planner events, and the same
    connect-time push. Each route shell starts the folder session itself
    (design review 3 T1), so a cold `#/note/<uuid>` opens the folder first.

The implementation differences and later changes are recorded in
[revision log 12.4–12.9](revision_log.md). Follow-up details are in
[deferred findings](deferred.md) and [#43](https://github.com/Trance-0/Notechondria/issues/43).

## Historical verification baseline

For current Jenkins checks see the repository's `Jenkinsfile`. These
figures refer to 0.1.202 only.

| Check | Result |
|---|---|
| `flutter test test/local_folder/ -r compact` in `frontend/notechondria_shared` | 353 pass |
| Full shared suite | All pass except 3 pre-existing failures in `test/version_update_banner_test.dart` |
| `test/smoke_test.dart` per app | Editor 15, planner 22, portal 23 |
| `flutter analyze` | Editor 99, planner 105, portal 123, shared 7 issues; 0 errors each |
| Backend contract (`backend/notes/test_api_contract.py`) | 42 fixtures |
| Chromium OPFS (`test/local_folder_opfs_test.dart`, `test/local_folder_opfs_timing_test.dart`) | 8 of 8, including the timing test |

## 0.1.203 hardening

See [revision log 12.7](revision_log.md) for the index cache extraction,
protection of unreadable records and disconnect handling. Later findings
remain traceable in [deferred findings](deferred.md).

## Interchange and later decisions

- Phase 4a and 4b added [structured archives](../../export_format_v1.md).
  Device and managed folder exports share a format, with optional folder
  history and assets. Empty folders can resume an interrupted restore.
- Phase 4c and 4d cover [change notifications and locking](security_and_tabs.md)
  and [explicit adoption of a cloned account backup](storage_rules.md).
- Direct GitHub writes from folder mode and local credentials (Q6 and Q7)
  are deferred under [#50](https://github.com/Trance-0/Notechondria/issues/50).
  Use [course files and GitHub](../../integrations/course-repo-format.md) to
  create a course from the template, export Markdown and bind a repository
  from an authenticated cloud account.
- The [API specification](../../api/backend_api_spec.md) records Q14's 42
  backend cases and Q17's separate folder session and logout shapes.
