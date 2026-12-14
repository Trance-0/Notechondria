# Notechondria

Build a personal knowledge base from Markdown notes, short posts and courses.
Open [Portal](https://trance-0.github.io/Notechondria/portal/) to read and share,
[Editor](https://trance-0.github.io/Notechondria/editor/) to write or import,
and [Library](https://trance-0.github.io/Notechondria/planner/) to browse collections.

**Topics** groups notes by course, module, tags and recurring title words.
**Bookmarks** saves things to return to. **History** lists deliberately opened
notes on this device. You can pause or clear it independently.

## Bring your notes

| Goal | Start here |
| --- | --- |
| Write without an account | Create a local draft or [use a folder](docs/development/local_folder_mode.md) in desktop Chromium |
| Restore a device or folder | Import a [`.nchron` archive](docs/export_format_v1.md) after reviewing its contents |
| Start an organized course | In the cloud app, choose **Settings → Developer → Course files and GitHub → Create from template** |
| Edit course files in a repository | [Export the Markdown ZIP, link a repository and preview changes](docs/integrations/course-repo-format.md) |
| Back up a cloud account | Use [GitHub Sync](docs/integrations/github-sync.md) with a dedicated private backup repository |

The [stable release](https://github.com/Trance-0/Notechondria/releases/latest)
includes a starter ZIP, the web bundle, the desktop and mobile builds and the
[MCP client](cli/README.md). See the [user guide](https://trance-0.github.io/Notechondria/docs/)
and [release notes](docs/versions/0.1.204.md).

## Project

- [Three Flutter apps and their shared package](frontend/README.md) use the same
  reading controls and independent device storage. The Library keeps the
  existing `planner_app` directory and URL.
- [Django and PostgreSQL](docs/server/backend.md) serve the [REST API](docs/api/backend_api_spec.md).
  The [public handshake](https://notechondria.trance-0.com/api/v1/handshake/)
  identifies the deployed backend. Sign-in uses [Casdoor](docs/integrations/casdoor-setup.md)
  with a password fallback.
- [Jenkins](deployment/jenkins/README.md) runs all tests. Only [verified stable
  releases](docs/deployment/release.md) publish the apps, packages and Pages.
  A push to `main` triggers verification. No Pages branch is pushed.
- [Development guide](docs/development/local_dev.md) · [Deployment](docs/deployment/overview.md)
  · [Storage and recovery](docs/operations/postgres_migration.md)
  · [Project rules](docs/AGENTS.md) · [Open issues](https://github.com/Trance-0/Notechondria/issues)
