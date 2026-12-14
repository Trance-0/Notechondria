# Jenkins and Docker deployment

The [release guide](release.md) describes the sequence for promoting an
approved commit. The public API runs separately on [Northflank](northflank.md).
The stack on spark-e004 uses its own persistent PostgreSQL and media volumes.

## Jobs

| Jenkins job | Runs when | Scope |
| --- | --- | --- |
| `notechondria-verify` | An operator submits a committed snapshot | Isolated release candidate, no deployment |
| `notechondria` | GitHub main webhook | Rechecks the exact remote commit, archives candidate files |
| `notechondria-release` | An operator supplies the stable tag and SHA | Promotion, backup and live checks |

The Docker controller receives `githubPush()` on its existing SCM job. The
native controller owns the two manual jobs. Use the checked-in definitions
and [host instructions](https://github.com/Trance-0/Notechondria/blob/main/deployment/jenkins/README.md)
to restore them. Keep controller access, private environment files, user data
and database dumps outside the checkout.

## Required checks

- Check free RAM, cores, running containers and actual cgroup limits.
  The serialized BuildKit worker uses 8 GiB and four cores. Stop if there is
  insufficient headroom. Limit builds and terminate after five minutes of
  silence. Retry only an isolated failing stage before the complete run.
- Check Django migration consistency and run Django tests using
  `notechondria.settings_test`, in-memory SQLite and temporary media.
  Run the standalone CLI suite. No network or production data is mounted
  into this test container. Archive synthetic API contract outputs.
- Run Flutter localization generation, analysis, the shared suite, Chromium
  file storage tests and all three app suites. The browser storage test hook
  is limited to the test build.
- Compile all three release bundles with their project-site base paths.
  Verify version markers, local fonts, startup, accessible notes, independent
  library storage, bookmark and history controls, and boot failure handling
  in Chromium. Build the documentation and check the release chapter.
- Build the downloadable Markdown starter and MCP distributions. Archive
  checksums with the exact SHA.

## Production safeguards

The release job checks the public tag, approved Jenkins status and artifact
checksum before copying host settings. A stable backend build checks the
runtime inputs against the verified image. It also checks the SHA when a
cloud builder provides one. The version and verified commit appear in
`GET /api/v1/handshake/`.

The job requires the existing database and a working credential check. It
backs up PostgreSQL before any service is recreated. If storage or
credentials fail, restore the matching mount and private environment.
Never initialize an empty cluster over an existing installation.

After migrations, the gateway serves `/api/`, `/mcp/`, `/auth/github/callback`,
`/static/`, `/media/`, `/editor/`, `/planner/` and `/portal/`. The default loopback
gateway port is `9060`. Check the configured port on the target host. Confirm
backend identity, static assets, browser rendering and authentication
configuration. The browser uses a disposable profile with synthetic local
drafts and makes no changes to cloud notes.

## Recovery

For data migration and rollback, follow the [PostgreSQL runbook](../operations/postgres_migration.md)
and [media backup guide](../operations/local_backup_restore.md). Preserve
the most recent working images and record the failed build and tag. Confirm
both version and content before removing any older deployment.
