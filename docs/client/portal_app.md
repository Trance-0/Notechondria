# Portal app (`frontend/portal_app/`)

The [Portal](https://trance-0.github.io/Notechondria/portal/) opens on **Discover**. Readers can browse public notes, posts and courses without signing in. The [Editor](editor_app.md) focuses on writing and the [Library](planner_app.md) on collecting course material.

## Discover and read

- **Discover** shows short posts with the text first. Longer notes lead with a title and excerpt. A card can include an author, date, cover, topic labels and a bookmark button.
- Use search, sort and time filters to narrow the feed. Tap a label to browse **Topics**. The groups reflect loaded material and bookmarks, so more topics can appear as you read further.
- Open a card for a full-screen article. Tap the bookmark on the card or in the reader to add or remove it. **History** is local to this app and device. Signed-in bookmarks on cloud notes sync with your account. See [privacy and offline behavior](notechondria_shared.md#reading-history-and-bookmarks).
- **My notes** brings together your own writing. When signed in and online, filter by private notes, public notes or local drafts.
- **Courses** opens a collection. Choose a module, subscribe to a course, or add notes to one you own. **Settings** manages accounts, appearance and storage.

On a phone, use the bottom navigation bar. The filters scroll horizontally, and the bar hides while the keyboard is open. On wider screens, the sidebar lists subscribed courses.

## Write a short post

Choose **Write a post** in the feed. The composer opens above the keyboard. The first line supplies the title, up to 60 characters. **Save** keeps the post private. To share it, sign in online, turn on **Public** and choose **Publish**. Anyone can then read it in Discover or by link.

Signed-out or offline writing creates a local draft. If cloud creation fails and the app saves a local copy, check **My notes** before trying again. A connected folder stores posts in that folder. Only a cloud session can publish.

## Links and storage

| Portal URL fragment | Opens |
| --- | --- |
| `#/topics`, `#/bookmarks`, `#/history` | The corresponding tab in Discover |
| `#/notes` | My notes |
| `#/note/<uuid>` | A single note in the active account or folder |
| `#/courses/<slug>` | Course details |
| `#/courses/<slug>/m/<key>` | The matching module when present |
| `#/settings` | Settings |

A fresh note link restores the active session before loading details. If a connected folder needs permission, reconnect it first. A folder link cannot grant another reader access to your files.

For a device backup, use **Settings → Local data**. On supported desktop browsers, signed-out users can open a managed folder or [restore an archive into an empty one](../export_format_v1.md). To organize a cloud course as Markdown, follow [Create from template](../integrations/course-repo-format.md#start-from-the-template).

## Source map

| Source under `lib/` | Responsibility |
| --- | --- |
| `app_shell.dart`, `core/build_page.dart` | Navigation, routed note links and account or folder state |
| `modules/learner.dart` | Discover and My notes, search, sorting, pagination and post composition |
| `modules/course.dart` | Course selection, module links and owner actions |
| `components/note_route_page.dart` | Resolve the current session and open a linked note |
| `core/note_crud.dart` | Save notes and posts, including local fallback after a failed cloud create |

Discover loads paginated notes and can show recent notes from the [front page](../api/backend_api_spec.md#courses-and-discovery) while the first page loads. The former Activity tab, heatmap and upcoming events are absent.
