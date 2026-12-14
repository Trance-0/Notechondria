# Editor app (`frontend/editor_app/`)

Use [Editor](https://trance-0.github.io/Notechondria/editor/) to write Markdown, add attachments and organize drafts into categories. Use the [Library](planner_app.md) for course collections or [Portal](portal_app.md) to discover public writing and publish short posts.

## Write and find notes

- Start in **All Notes**. Choose a category to narrow the feed, or use the scope menu to show local drafts. Signed-in cloud users can also switch between personal, private and public notes.
- Tap a card to read it. Choose the pencil on a draft or a note you own to edit. The editor supports plain text and live Markdown. Open note details to change metadata or inspect saved versions.
- Tap the floating compose button for a new note. On phones it moves out of the way while the keyboard is open. Open the navigation drawer for categories and settings. On wider screens those controls stay in the sidebar.
- Choose **Topics** to explore related writing. Tap a bookmark on a card or in the reader to save it. **History** lists recently opened notes on this device. Clearing it leaves the note's saved versions intact. See [reading history and bookmarks](notechondria_shared.md#reading-history-and-bookmarks).

Categories correspond to courses. A note with no course appears in the uncategorized group. A signed-in migration moves notes from old owned `Inbox` categories into that group and removes the duplicate categories. Subscribing privately to a course keeps ownership with its author.

A copied Editor note link uses `#/notes/<uuid>`. Public notes can open read-only from a fresh browser. A private link still requires an account with access.

## Import and export

| What you have | Where to start | Result |
| --- | --- | --- |
| One Markdown or text file | Use the upload icon in the feed or long-press compose. | A new note from `.md`, `.mdx`, `.markdown` or `.txt`. |
| ZIP of Markdown files | Use the same upload control. | One note per readable Markdown or MDX entry. Other files, including media, are skipped. Repeating this import can create duplicates. |
| Apple Journal ZIP | **Settings → Developer → Import Apple Journal ZIP** | The importer reads Markdown and JSON entries, stores referenced media locally and creates drafts in a new or existing local category. Review them before explicitly syncing. |
| Device or managed folder backup | [Restore a `.nchron` archive](../export_format_v1.md) | Preview the source, destination and counts before replacing device data or restoring to an empty folder. |
| A course you want to maintain in GitHub | [Course files and GitHub](../integrations/course-repo-format.md) | Create from the template, export a Markdown ZIP, commit it to a dedicated repository and link that repository to the cloud course. Preview changes before import. |

To export a note, open it in the reader and choose **Options → Export markdown**. Save Markdown or a ZIP, optionally including metadata and other available notes in its category. For repeated imports from the same repository, use the course workflow so file paths can identify existing notes.

## Local storage

The browser keeps local drafts, categories, settings, cache and logs in app-specific storage. The web attachment store uses IndexedDB. Clearing site data can erase drafts and attachments. Export a private backup before changing devices or clearing storage.

On supported desktop browsers, signed-out **Settings → Use a local folder (no account)** lets you manage the files directly. The shared [folder implementation](../development/local_folder_mode.md) serves notes, attachments, covers, versions, trash and search from the chosen folder. Reconnect the same folder if the browser needs permission again. Direct folder-to-GitHub sync is deferred.

## API client contract

`lib/core/client.dart` defines the client interface. `lib/core/http_client.dart` handles the HTTP transport and checks the [backend handshake](../api/backend_api_spec.md#connection-and-authentication) before saving an API server change. Sign in with Casdoor or the existing-account password fallback.

| Source under `lib/` | Responsibility |
| --- | --- |
| `app_shell.dart`, `core/build_helpers.dart` | Navigation, category selection, account and storage context |
| `modules/learner.dart` | Combine visible local drafts with paginated notes and provide search, edit and sync actions to the shared feed |
| `modules/note_editor.dart`, `modules/note_metadata.dart` | Writing, attachments, snapshots and version recovery |
| `core/note_crud.dart`, `core/apple_journal_import.dart` | Individual note operations, Markdown import/export and Apple Journal import |
| `core/local_store.dart`, `core/local_folder_connect.dart` | Device storage, folder connection, recovery and draft transfer |

See the [shared package](notechondria_shared.md) for common UI, data handling and startup diagnostics.
