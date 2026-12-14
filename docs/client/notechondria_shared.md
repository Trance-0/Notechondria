# `notechondria_shared` package

[Editor](editor_app.md), [Library](planner_app.md) and [Portal](portal_app.md) share one Flutter package in `frontend/notechondria_shared/`. Each app chooses which notes to load, what users may edit and how to open links. The package supplies the reading experience, account controls, local storage adapters and startup recovery.

## Reading and discovery

| Tab | What you can do |
| --- | --- |
| **Feed** | Search notes and posts. Open a card to read it. A longer note leads with its title, excerpt and optional thumbnail. A short post leads with its text and can show a larger image. |
| **Topics** | Tap a label or choose a topic by name and count. The index combines currently loaded notes with bookmarks. Loading more pages can reveal additional groups. |
| **Bookmarks** | Tap the bookmark icon on a card or in the reader. Tap it again to remove the saved item. Search the saved list independently of the feed. |
| **History** | Reopen a recently viewed item by day. Remove one entry, pause or resume recording, or clear the entire list. |

Topics use course and module names, available tags, title prefixes, hashtags in titles and previews, and recurring title words. Two notes titled *Climate: Rainfall* and *Climate: Winds* share the topic *Climate*. The grouping is computed locally and leaves the original text, tags and course assignments intact.

On small screens the tab strip scrolls horizontally. Dragging the list dismisses the keyboard. The full-screen reader keeps Back and Bookmark within reach above the article. On large screens the text column is limited to 780 logical pixels. The host supplies the Markdown renderer and supported actions.

## Reading history and bookmarks

**History stays on this device.** Each app separates guest and signed-in data by server and account, and folder data by folder identity. The list holds up to 100 distinct recently opened items. Reopening one moves it to the top. A summary can contain a title, author and a short excerpt. Browsing the feed does not mark every visible card as read.

Clearing history leaves the notes, bookmarks and saved note versions intact. To recover an earlier draft of a saved note, open its version history. To stop recording future reads, pause history in the relevant app and account.

**Cloud bookmarks follow the account.** Signed-in changes to cloud notes go through the [bookmarks API](../api/backend_api_spec.md#notes-versions-and-bookmarks). Changes made offline wait on the device. Reopen Bookmarks when online to refresh. Only readable notes are returned, and a bookmark grants no additional access.

Bookmarks for guest content, unsynced drafts and folder notes stay on the device. When a draft becomes a saved note, the app can carry over its bookmark and the original reading time. A bookmark on a draft promoted to the cloud can then sync. Device reading lists and pending bookmark changes stay outside [`.nchron` exports](../export_format_v1.md).

## Implementation map

| Source under `lib/src/` | Responsibility |
| --- | --- |
| `knowledge/knowledge_feed.dart` | `KnowledgeFeed`, card layout, search, paging, refresh, tabs and the bookmark button |
| `knowledge/note_topics.dart` | `NoteTopics`, short-post detection and preview text |
| `knowledge/knowledge_library.dart` | Session identity, saved summaries, local history and queued bookmark changes |
| `components/knowledge_reader.dart` | `KnowledgeReader`, selectable article text and reader actions |
| `local_folder/` | Folder selection, permissions, file-backed API transport, route handlers and recovery |
| `utils/local_archive.dart`, `utils/archive_drafts.dart`, `local_folder/folder_archive_bridge.dart` | Archive validation, queued media, managed snapshots and empty-folder restores |
| `utils/local_attachment_store*.dart` | Attachment bytes in IndexedDB on web and app documents on native platforms |
| `settings/developer_menu.dart`, `settings/github_course_sync.dart` | Shared settings entry and [course template, export and repository binding](../integrations/course-repo-format.md) |
| `components/mcp_skill_section.dart` | MCP skill editor and [GitHub App account backup](../integrations/github-sync.md) controls |

The [folder design](../development/local_folder_mode.md) describes how a desktop browser can use a selected folder without a cloud account. Direct folder-to-GitHub sync is deferred.

## `src/app_shell/` — state mixins

Mixins on `State<StatefulWidget>` with abstract getters for the
handful of fields each concern needs. The apps compose them onto
their `_AppShellState` to keep per-app `app_shell.dart` under the
1000-LOC cap.

| Mixin / file | Role |
| --- | --- |
| `AppShellLogMixin` (`app_shell_log_mixin.dart`) | UI log ring (`uiLogs`, `logController`), `log`, `appendUiLog`, `timed<T>`, `refreshState`, `showMessage`. |
| `AppShellAuthActionsMixin` (`app_shell_auth_actions_mixin.dart`) | The password fallback calls `login` and installs the session through `applyAuthPayload`. |
| `AppShellOAuthMixin` (`app_shell_oauth_mixin.dart`) | `launchOAuth` saves the login or bind intent. `handleOAuthCallback` completes Casdoor sign-in and preserves the URL fragment for deep links. |

Each app implements `AuthClient` from `auth_client.dart`. It covers
password login, Casdoor configuration and code exchange, linking and
unlinking accounts, settings, `checkSession` and `logout`. See the
[session contract](../server/creators.md#sessions).

`AppShellSessionMixin` exposes the active reading library and cloud integration controls. The course, draft and local persistence mixins share data handling between apps. `url_strategy.dart` and `url_strategy_web.dart` keep browser history handling behind a conditional import.

## Shared controls

| File under `src/components/` | Public widget or helper | Use |
| --- | --- | --- |
| `auth_dialogs.dart` | `AuthHub`, `EmailPasswordDialog`, `FeedbackText` | Sign in with Casdoor or the password fallback. The password dialog identifies the backend host when given an `apiBaseUrl`. |
| `casdoor_link_challenge_dialog.dart` | `CasdoorLinkChallengeDialog` | For a new Casdoor identity, prove ownership of an existing account or choose to create one. |
| `copyable_feedback.dart` | `CopyMessageButton`, `showCopyableSnackBar` | Give dialogs and transient messages selectable feedback and an explicit copy action. |
| `debug_log.dart`, `debug_widgets.dart` | `DebugLogCard`, `ApiDebugCard` | Inspect recent diagnostics from Settings. |
| `wide_course_sidebar_section.dart` | `WideCourseSidebarSection` | Reuse the collapsible course list in Library and Portal. |
| `load_error_banner.dart`, `startup_failure_view.dart` | `LoadErrorBanner`, `StartupFailureView` | Show the cause and recovery choices when startup fails. |

## Startup and recovery

- `runGuardedApp` prepares storage before mounting the app. The web page displays a loading message until the first frame and offers Reload if bootstrap fails. Flutter errors before the first frame surface through the startup fallback.
- Each app's `core/bootstrap.dart` uses `runWithStartupBudget`. A backend request can wait up to ten seconds. After a timeout, subsequent requests in that pass fail fast. Retry starts another pass. Independent background work uses `runOutsideStartupBudget`.
- `AppShellLogMixin.startupStep` records each stage, duration and outcome under `<App>.Startup/<step>`. `describeRequestFailure` distinguishes timeouts, connection failures and unexpected responses. It removes query strings and redacts authorization values.
- If local content is available, the load error banner offers recovery actions such as **Work offline** and **Retry**. A startup exception can show the full-page fallback with a copyable message.
- `VersionUpdateBanner` compares the stamped `APP_VERSION` against the server handshake's `version` and `min_frontend_version`. It distinguishes an available update, a rollout and an unsupported frontend.

## Consuming the package

Each app declares a path dependency on `../notechondria_shared` and imports the public library.

```dart
import 'package:notechondria_shared/notechondria_shared.dart';
```

Reuse existing widgets and helpers before adding app-specific copies. Export only the symbols hosts need from `lib/notechondria_shared.dart`. Maintain English and Chinese strings in `lib/l10n/` and regenerate the localization files through the build. Jenkins runs the shared package and app suites together.
