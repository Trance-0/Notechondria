# Library app (`frontend/planner_app/`)

[Notechondria Library](https://trance-0.github.io/Notechondria/planner/) brings notes and course collections together. Existing links still use `/planner/`. The app keeps its original storage keys so existing local notes and courses remain accessible.

## Find and organize material

1. In **Library**, search the feed or open **Topics**. A topic can bring together notes from multiple courses and your bookmarks. Tap a topic under any card to explore it.
2. Open a note or post to read it full screen. Tap the bookmark icon to keep it. **History** groups recent reads by day. You can remove an entry, pause recording or clear the list. See [reading history and bookmarks](notechondria_shared.md#reading-history-and-bookmarks) for what stays on the device.
3. Open **Courses** to search course titles and descriptions. Filters appear for available collections, including your own courses, subscriptions and public courses. Select a course and use the module filters to narrow its notes.
4. Create a course with the folder button or use the plus button to write a note. The note menu offers Markdown export. For your own notes, it also offers editing, moving to the recycle bin and syncing eligible drafts.

On phones, switch between **Library**, **Courses** and **Settings** with the bottom bar. It hides while you type. Swipe vertically through results to dismiss the keyboard. On wide screens, the sidebar keeps courses within reach.

## Bring in a collection

- For a single note, choose **Import markdown** in the Library header. For broader writing and attachment tools, use [Editor](editor_app.md).
- For a reusable cloud collection, open **Settings → Developer → Course files and GitHub** while signed in and online. Create a starter course, export its Markdown, then link your repository and preview the first import. The [course guide](../integrations/course-repo-format.md) explains which files will update existing notes.
- For device data, choose **Export device archive** or **Restore device archive** in **Settings**. For an account-free library on supported desktop browsers, choose **Use a local folder (no account)** while signed out. An empty folder can [start from a `.nchron` archive](../export_format_v1.md). The active folder stores notes and courses on disk.

## Older Planner data

The Activity section, deadline controls, calendar imports and heatmap were removed from the apps. Reading history is a private list of notes you opened. It does not record study sessions or score activity.

### Calendar subscription flow

Older clients used the [compatibility APIs](../api/backend_api_spec.md#compatibility-routes) for subscriptions and events. The Library has no subscription screen. Direct folder access does not refresh calendar URLs.

### Offline calendar import (0.1.199)

Earlier releases could import iCalendar files. Legacy records can still occur in saved data. New [local archives](../export_format_v1.md) omit subscription URLs, calendar feed files and cached feed copies.

## Source map

| Source under `lib/` | Responsibility |
| --- | --- |
| `app_shell.dart` | Library routes, responsive navigation, course shortcuts and startup recovery |
| `modules/learner.dart` | Drafts and loaded notes, reader, note menu and editor |
| `modules/course.dart` | Course search, creation, subscriptions and module filters |
| `core/local_folder_connect.dart` | Folder connection and reconnection, local data transfer |
| `modules/settings.dart` | Account, storage, appearance and developer controls |

The [shared package](notechondria_shared.md) owns the feed, topics, history, bookmarks, reader and local folder transport.
