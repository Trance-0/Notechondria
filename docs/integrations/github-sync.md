# GitHub Sync for account backups

Use this experimental feature to save a copy of your cloud account data to a private GitHub repository. A backup can include private notes, email, settings and the full text of your MCP skill. Give repository access only to people who should see all of that data.

| Goal | Use |
| --- | --- |
| Organize a course as Markdown and review incoming changes | [Course files and GitHub](course-repo-format.md) |
| Move local drafts, attachments or a managed folder to another device | [`.nchron` export and restore](../export_format_v1.md) |
| Back up cloud profile, courses, notes and selected data | **GitHub App and private backups** |

## Connect the GitHub App

1. Sign in to the [web app](https://trance-0.github.io/Notechondria/portal/) with your cloud account. On mobile or desktop, complete authorization on the web first, then reopen the installed app’s settings. In **Settings → Developer**, open **GitHub App and private backups** below **Course files and GitHub**.
2. Choose **Install Notechondria GitHub App**. Grant access to the repositories you want to use and complete the GitHub authorization in the popup. If GitHub installed the App without authorizing your user, the popup asks for that second step. Older connections require one-time reauthorization. An organization installation requires an active organization administrator.
3. Return to Notechondria. For a single course, continue in **Settings → Developer → Course files and GitHub**. You can leave the account backup target unselected.
4. For an account backup, select a **separate private repository** under **Private backup repository**. Use a repository with an initial commit. The backup writes its own `README.md` and data tree. Check the destination before choosing **Push now**.

**Disconnect** removes the installation link from Notechondria. To revoke repository access, remove or reconfigure the App in GitHub. Disconnecting leaves previous commits intact. Local folders support file import and export. Direct folder-to-GitHub sync is deferred.

## What a push saves

Each manual push uses the Git Data API to update the selected branch in one commit. By default, hosted assets stay on the server. Turn on **Include assets** to also copy available avatar, note cover and attachment bytes. The caps are 50 MiB per file and 200 MiB of assets per push. Review `skipped_assets` in the manifest.

```text
README.md
manifest.json              # schema_version 1, export time, file list and asset options
profile/
  creator.json             # profile and account metadata
  settings.json            # app settings and update time
  skill.md                 # MCP skill
courses/<slug>.json
notes/
  <uuid>.md                # text and YAML frontmatter
  <uuid>.meta.json         # metadata and client draft ID
planner/
  events.json              # legacy events
  feeds.json               # feed metadata, subscription URLs omitted
assets/                    # optional
  avatar.<ext>
  notes/<uuid>/cover.<ext>
  notes/<uuid>/attachments/<attachment-uuid>.<ext>
```

The current export includes active notes. Recycle-bin entries, note versions, bookmarks and device reading history are outside this format. Earlier files can remain in the repository after an item has been deleted in the app. Compare the checkout against `manifest.json` before restoring.

## Use a backup in a local folder

To work offline, select a local copy of a schema v1 account backup on the folder connection screen. Choose **Adopt GitHub backup**. This replaces the copy's root manifest with a folder manifest, keeps the original manifest data under `github_sync_manifest` and scans the files for IDs. Keep a clean backup separately. Adoption works on disk and establishes no GitHub connection.

## Restore a cloud backup

Use a trusted checkout of the backup and an existing destination account. The restore script reads files from disk, updates settings and creates or updates courses and notes through the API. Review the checkout and preview its requests first.

```sh
python backend/scripts/github_sync_restore.py \
  --repo-path /path/to/backup \
  --api-base https://notechondria.example/api/v1 \
  --token "$NOTECHONDRIA_API_KEY" --dry-run --verbose
```

Remove `--dry-run` only when ready to write. Add `--include-assets` to re-upload bundled files. Notes reuse `client_draft_id` when possible. Repeated restores may duplicate planner records or attachments. Review previous sharing settings and reconfigure any calendar subscriptions separately.

## Backend configuration

Set both the GitHub App's **Setup URL** and primary **Callback URL** to the backend's `/auth/github/callback`. Configure `FRONTEND_ORIGIN` with the exact frontend origin, including scheme and any non-default port. The backend verifies that the GitHub user can administer the installation. Configure read access to metadata and read/write access to repository contents. Organization installations additionally need read access to **Members**.

Keep App credentials on the server. Browser and folder flows require no pasted GitHub token.

```text
FRONTEND_ORIGIN=https://notes.example
GITHUB_DATA_SYNC_APP_NAME=notechondria-data-sync
GITHUB_DATA_SYNC_APP_CLIENT_ID=<client ID>
GITHUB_DATA_SYNC_APP_CLIENT_SECRET=<client secret>
GITHUB_DATA_SYNC_APP_PRIVATE_KEY=<PEM with escaped newlines>
GITHUB_DATA_SYNC_APP_INSTALL_URL=https://github.com/apps/notechondria-data-sync/installations/new
```

All integration endpoints require authentication and use the prefix `/api/v1/integrations/github/`.

| Method and path | Effect |
| --- | --- |
| `GET status/` | Installation state, setup URL, callback origin, verified `installation_id`, selected target and last push result |
| `POST callback/` | Verifies a new installation or selects an accessible account backup repository |
| `GET repos/` | Returns `repositories` visible to the installation |
| `POST push/` | Returns `commit_sha`, `include_assets` and `prune_orphans` |
| `DELETE status/` | Disconnects the account |

To connect, the popup flow sends `{"installation_id":"12345","proof":"<one-time handle>"}` to `POST callback/`. The one-time proof expires after two minutes. For an existing verified connection, read `installation_id` from `GET status/` and send `{"installation_id":"12345","repo_full_name":"owner/backup"}` to `POST callback/`. The backend reads the account and default branch from GitHub. It accepts only accessible private backup repositories and rejects any already bound to a course. The MCP tool `connect_github_app` can select a repository for a verified installation. The initial connection requires the GitHub authorization flow.

If the branch moved since the last recorded account push, the API returns 409 with `conflict: true`. Inspect intervening commits before deciding whether to explicitly overwrite the affected files with `force: true`. The optional `prune_orphans: true` removes files under `assets/notes/<uuid>/` for notes no longer active. Both options default to false. These controls apply to account backups. Course writes have [separate settings](course-repo-format.md#optional-writes-back-to-github).
