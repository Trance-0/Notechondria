# GitHub App integration

The GitHub App grants the cloud backend access to selected repositories. It is separate from [Casdoor sign-in](casdoor-setup.md).

1. Follow [backend configuration](github-sync.md#backend-configuration) for the server credentials, setup and OAuth callback URLs, and permissions.
2. [Connect the GitHub App](github-sync.md#connect-the-github-app) and authorize the installation.
3. Choose a workflow. Use [Course files and GitHub](course-repo-format.md) to create a course, export Markdown and preview repository changes. Use [GitHub Sync](github-sync.md) for a cloud account backup to a separate private repository.

Course imports and manual backups use the GitHub API. Neither workflow needs a repository webhook or permission to open pull requests. For local folders, use [structured archives](../export_format_v1.md).
