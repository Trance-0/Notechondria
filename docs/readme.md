# Build a knowledge library

[Start reading](https://trance-0.github.io/Notechondria/portal/) or
[create a note](https://trance-0.github.io/Notechondria/editor/). You can use
local drafts without signing in. To share notes between apps, use a cloud
account or connect the same folder in desktop Chromium.

## Find a thread across notes

Give a note a title like **Botany: leaf veins**. Add `#Botany` to a short post
or assign a module to the note. In **Topics**, select **Botany** to read related
entries together. The app groups loaded notes using courses, modules, explicit
tags, title prefixes and repeated words. These suggestions leave your Markdown
unchanged. Load more notes to broaden the groups.

| View | What you can do |
| --- | --- |
| [Portal](client/portal_app.md) | Read the feed, write a short post or open an article. Check visibility before sharing. |
| [Editor](client/editor_app.md) | Write, edit or import Markdown. The editor can read a ZIP of Markdown files. |
| [Library](client/planner_app.md) | Browse by course, search your collection and reopen saved notes. Older links still use `/planner/`. |
| Bookmarks | Tap the bookmark on a card or in the reader. Tap it again to remove it. Signed-in bookmarks for cloud notes sync with your account. |
| History | See the last 100 distinct notes you opened in this app. Pause new entries, remove one visit or clear the list. |

History stays on this device. Browsing the feed records no visits. Clearing
history leaves notes and bookmarks in place. Guest drafts, folder data and
cloud accounts have separate reading lists.

## Use a template and your own repository

1. Sign in. Go to **Settings → Developer → Course files and GitHub**. Select
   **Create from template**. Enter a course title. The template creates an
   overview linked to an example note. You can edit them immediately.
2. Choose **Export Markdown ZIP** to get `notechondria.course.yaml` and the
   `notes/` tree. Read the files before committing them. A course export can
   include private text. It excludes media, settings and previous versions.
3. Extract the ZIP at the root of a separate private repository. Authorize the
   GitHub App for that repository. Select **Show repositories**, choose the
   repository and confirm the course. Linking starts with writes disabled.
4. Select **Preview import**. Check the branch, sections and counts, then
   confirm the changes you want. Imported updates keep a previous version.
   If a file or note changed after preview, review the new preview.

Course titles and descriptions are discoverable. Subscribers can read course
notes by link. See the [format guide](integrations/course-repo-format.md)
for Markdown, MDX, matching and write settings, or download the
[standalone starter ZIP](https://github.com/Trance-0/Notechondria/releases/download/v0.1.204/notechondria-course-template-v0.1.204.zip).

## Protect your data

- **Device drafts** belong to the app and browser profile where you wrote them.
  Use the local data settings to create a [`.nchron` archive](export_format_v1.md)
  before clearing browser storage or switching devices.
- **Local folders** keep managed files on disk. Connect a folder in desktop
  Chrome or Edge with read and write permission. To restore an archive, choose
  an empty destination. [Folder mode](development/local_folder_mode.md) works
  without a cloud account. It does not push files to GitHub.
- **Cloud accounts** store synced notes on the selected backend. For a
  [GitHub account backup](integrations/github-sync.md), choose a separate private
  repository and include media if you need copies of uploaded files. Existing
  GitHub links require one reauthorization in this release.

## On a phone

Use the tabs above the search field. Scroll the tab strip if a large text size
hides a tab. Choose a topic or bookmark without leaving the feed, then tap an
entry to read. On Android Chrome or iOS Safari you can add the app to your
home screen. A saved web shortcut uses that browser's storage.

## Startup when the backend is down

If your account server is unavailable, retry or choose **Work offline**. A
temporary connection failure keeps your saved session. In Settings, turn off
offline mode to reconnect. A disconnected folder has its own reconnect action.
When the web loader itself fails, the startup screen offers a reload control
in the saved language and theme.

## More information

[Releases and downloads](deployment/release.md) ·
[API reference](api/backend_api_spec.md) ·
[MCP client](server/mcp.md) ·
[Local development](development/local_dev.md)
