# Deployment overview

| Surface | Source | How to verify |
| --- | --- | --- |
| [Public web apps](https://trance-0.github.io/Notechondria/) and [docs](https://trance-0.github.io/Notechondria/docs/) | The Pages archive from a published stable GitHub release | Compare [release metadata](https://trance-0.github.io/Notechondria/release.json) with the tag and run the Jenkins browser probe |
| [Public API](https://notechondria.trance-0.com/api/v1/handshake/) | [Northflank](northflank.md) builds the backend from release-verified sources | Compare the handshake version and build commit with the tag |
| Full stack on spark-e004 | [Manual Jenkins promotion](deploy.md) of the stable tag | Verify the gateway, database backup, handshake and compiled apps |
| Native applications and MCP | [GitHub Releases](https://github.com/Trance-0/Notechondria/releases) | Verify the published checksums and platform labels |

## Choose a deployment

Use the [release guide](release.md) for the public application. Jenkins performs
testing, including the browser checks. GitHub Actions builds native distribution
files on matching operating systems and publishes the verified Pages archive.
Keep credentials out of source and build artifacts.

For a separate development instance, consult the [local preview guide](local_preview.md).
For a new hosted backend, see the [Northflank](northflank.md) or [Render](render_free_tier.md)
notes. The hosted database and the spark-e004 database are independent. Do not
assume a new application image migrates user data between them.

## Storage and recovery

PostgreSQL stores account data and synced content. Uploaded files live in managed
media storage or in an R2 bucket on the cloud installation. Private environment
settings and backups must survive container replacement. See the
[PostgreSQL migration](../operations/postgres_migration.md) and
[backup and restore](../operations/local_backup_restore.md) guides before
changing storage or retiring a service. Configure [Casdoor](../integrations/casdoor-setup.md)
and the [GitHub App](../integrations/github-sync.md) for the exact frontend origin.
