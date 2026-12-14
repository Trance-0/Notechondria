# Working agreements

Use [GitHub Issues](https://github.com/Trance-0/Notechondria/issues) for individual requests, evidence and status. The [prior agreements](https://github.com/Trance-0/Notechondria/blob/main/docs/history/working-agreements-through-0.1.203.md) record the original scope.

## Current direction

- Prioritize reading, writing and automatically grouping notes and posts. The earlier Activity, deadline and passive tracking work is superseded. Preserve existing user data.
- Keep bookmarks independent of optional, device-local reading history. Test the shared library in all three apps and on narrow screens.
- Use [structured archives](export_format_v1.md) for device and folder data. Start a [course from a template](integrations/course-repo-format.md) before linking a repository. Keep account backups separate and course writes opt-in.
- Direct Git synchronization from local folders is deferred. Do not store GitHub credentials in the folder.
- Track physical folder-picker checks, store signing and external publishing approvals separately from automated coverage.

Follow the project-specific [agent rules](https://github.com/Trance-0/Notechondria/blob/main/docs/AGENTS.md) and [stable release process](deployment/release.md). Run all tests on Jenkins. A main push alone cannot establish release readiness.
