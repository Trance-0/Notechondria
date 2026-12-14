# Notechondria frontends

Three Flutter apps share a [reading experience](../docs/client/notechondria_shared.md). Use the same cloud account or connect the same local folder to read saved notes across apps. Device drafts belong to the app where you wrote them.

| App | Use it to | Source | Pages path |
| --- | --- | --- | --- |
| [Portal](../docs/client/portal_app.md) | Discover public writing, publish short posts and browse courses | `portal_app/` | `/Notechondria/portal/` |
| [Editor](../docs/client/editor_app.md) | Write Markdown, organize drafts, attach files and recover note versions | `editor_app/` | `/Notechondria/editor/` |
| [Library](../docs/client/planner_app.md) | Collect notes, follow courses and browse modules | `planner_app/` | `/Notechondria/planner/` |

## Read and organize

Open **Feed** for notes and posts. Tap a label for **Topics**, which groups loaded notes and bookmarks using course names, modules, tags, hashtags and title patterns. Grouping leaves the original notes unchanged. The Activity dashboard and deadline tracker have been removed.

Tap a bookmark on a card or in the full-screen reader. Signed-in bookmarks on cloud notes sync across devices. Local draft and folder bookmarks stay on the device. **History** keeps up to 100 recent reads per app and identity on this device. Pause it or clear it without affecting bookmarks or note versions.

On phones, Portal and Library use bottom navigation. Editor keeps categories in a drawer. On wider screens, the sidebar stays visible. Shared reading controls and English and Chinese translations live in `notechondria_shared/`.

## Move or back up data

- **Device or local folder.** Preview and restore a [`.nchron` archive](../docs/export_format_v1.md). Keep it private because the file is unencrypted. Supported desktop browsers can open a [local folder](../docs/development/local_folder_mode.md) without an account. Direct folder-to-GitHub sync is deferred.
- **One cloud course.** In **Settings → Developer → Course files and GitHub**, [create from the template](../docs/integrations/course-repo-format.md), export Markdown and commit it to your own repository. Link the course and preview changes before importing.
- **Cloud account.** Open [GitHub App and private backups](../docs/integrations/github-sync.md) in Developer settings and choose a separate private repository.

## Verification and publishing

The [Jenkins pipeline](../Jenkinsfile) runs tests and browser checks and packages the web apps with their release version, bundled runtime assets and correct base paths. Only an approved stable [GitHub release](https://github.com/Trance-0/Notechondria/releases) of the Jenkins-verified commit can publish the apps. A commit on `main` alone is a candidate. Pages opens Portal at the project root.

The default Pages API is `https://notechondria.trance-0.com/api/v1`. On `localhost` and `127.0.0.1` the apps default to same-origin `/api/v1`. See [frontend development rules](AGENTS.md) for shared code, localization and verification.
