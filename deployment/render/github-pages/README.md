# GitHub Pages

Use [stable promotion](../../../docs/deployment/release.md). Jenkins builds
the apps and docs together. The `.github/workflows/pages.yml` workflow
checks the published tag, digest and commit before deploying those bytes.

Select **GitHub Actions** in Pages settings and allow the approved version
tag in the `github-pages` environment. No Pages branch push is required.
The workflow declares the permissions it needs.

The project site serves `/Notechondria/editor/`, `/Notechondria/planner/`,
`/Notechondria/portal/` and `/Notechondria/docs/`. Confirm the deployed SHA
and version at [release.json](https://trance-0.github.io/Notechondria/release.json).
