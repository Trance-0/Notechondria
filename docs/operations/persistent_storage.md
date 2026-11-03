# Durable Docker storage and recreation

Assume the Jenkins and Notechondria stacks, containers and Docker volume
metadata may be destroyed. Authoritative data lives under
`/home/motuariki/Documents/DockerVolumes/<stack>/<volume-folder>`, following
the existing host convention used by Nextcloud and Immich. Named volumes use
`local` driver options `type=none,o=bind,device=<host directory>`. Removing
volume metadata does not remove those directories.

## Host layout

| Stack | Directory | Contents |
| --- | --- | --- |
| Jenkins | `jenkins/jenkins_home` | Controller credentials, jobs, plugins, build history |
| Jenkins | `jenkins/agent_home` | Agent identity, private env, retained job backups, Docker client/build definitions |
| Jenkins | `jenkins/agent_jenkins_home` | Agent image's secondary home mount |
| Jenkins | `jenkins/registry_proxy_home` | Proxy image's secondary home mount |
| Jenkins | `jenkins/workspace` | Agent remoteFS, checkouts and reports; same absolute path inside agent and host |
| Jenkins | `jenkins/config` | Reproducible controller Compose, agent Dockerfile, proxy source |
| Jenkins | `jenkins/migration_state` | Private manifests, old configs, database dumps and migration evidence |
| Notechondria | `notechondria/db_data` | Complete PostgreSQL 15 cluster, including rollback databases |
| Notechondria | `notechondria/media_data` | Uploaded/imported media |
| Notechondria | `notechondria/static_data` | Collected static files |
| Notechondria | `notechondria/logs_data` | Django file logs |
| Notechondria | `notechondria/gateway_config` | Gateway config, independent of Jenkins workspace deletion |
| Notechondria | `notechondria/secrets` | Private deploy.env and production reference |
| Notechondria | `notechondria/backups` | Pipeline PostgreSQL dumps retained outside build history |
| Notechondria | `notechondria/migration_state` | Previous production-import artifacts and rollback evidence |

Backups follow the existing naming convention:
`DockerVolumes/backups/<stack>_<volume>_<timestamp>.zip`. The migration made
cold verified ZIP archives and retained the old Docker-managed volumes for
rollback. Preserve Linux numeric owners and permissions, especially PostgreSQL
UID/GID and Jenkins UID 1000. Secret directories are private; do not make the
whole tree world writable to resolve an access failure.

BuildKit build caches are disposable and can be rebuilt. Their client
configuration is durable under `jenkins/agent_home/docker-config`; the agent
sets DOCKER_CONFIG accordingly. No required state is left only in the agent
writable layer. The Docker socket/binaries remain host integration mounts.

## Jenkins recovery

The versioned recipe is
`deployment/jenkins/controller/compose.yaml`; a matching copy and build sources
live under `DockerVolumes/jenkins/config/`. With existing host directories:

```bash
docker compose -f /home/motuariki/Documents/DockerVolumes/jenkins/config/compose.yaml up -d --build
```

The controller image is pinned to the existing Jenkins image digest. The
agent image is rebuildable from its Dockerfile, not dependent on an unrecorded
local image. If Docker's loopback registry proxy is absent and daemon proxy
settings prevent image downloads, temporarily run the persisted
`registry-proxy.py` on the host to bootstrap the image build, then stop that
host process before starting the proxy container. No Jenkins secret needs to
be regenerated when the controller and agent data directories are retained.

The controller remains on loopback :8081 and uses the existing public URL and
GitHub webhook. Agent remoteFS is
`/home/motuariki/Documents/DockerVolumes/jenkins/workspace`; the parent storage
root is mounted at the same absolute path inside the agent. This is required
because Docker bind sources are resolved by the host daemon. Both the PCP
and Notechondria jobs keep GitHub main/SCM behavior. The separate legacy
systemd controller on :8080 is outside this Docker stack.

## Notechondria recovery

Use the GitHub-SCM Jenkins job for builds/deployments. `prepare_storage.sh`
requires an existing PG_VERSION file and refuses an empty database directory;
it does not silently initialize over a missing migration. The pipeline reads
private `notechondria/secrets/deploy.env` and saves backups under
`notechondria/backups`. It stages gateway config into the persistent config
volume before starting the gateway.

For container-only recovery with existing software images, use the backend
and gateway Compose files with the private env and matching APP_IMAGE,
NGINX_IMAGE, APP_VERSION and build commit. Preserve those image identities;
Jenkins stamps them during a normal remote deployment. No source code mount
overlays the backend or frontends.

The alternate repository-root Compose target has separate
`fullstack_db_data`, `fullstack_static_data`, `fullstack_media_data` and
`fullstack_logs_data` backing folders under the same Notechondria stack
folder. It does not open the active Jenkins database directory with a second
PostgreSQL instance. Prepare those folders before first use; production data
remains in the Jenkins target's `db_data`. Its gateway uses the persisted
configuration folder too.

## Verification performed, 2026-11-03

- Logical backups included every Notechondria database before the move.
- Cold-copy manifests verified file bytes, symlinks, numeric ownership and
  modes for all migrated Docker volumes and the workspace.
- ZIP archives passed integrity checks in the host's existing backup schema.
- Ran `compose down --volumes` followed by recreation for the Jenkins stack,
  Notechondria backend and gateway. All host backing directories remained.
- Jenkins retained Notechondria build #17 and PCP build #3 histories, existing
  admin credentials, both SCM job definitions and agent identity. The agent
  reconnected on its new persistent remoteFS.
- Notechondria retained all 32 table fingerprints / 779 rows and its rollback
  database. API/frontend/assets/Casdoor health checks passed after recreation.

Migration artifacts are private under
`DockerVolumes/jenkins/migration_state/20261103T193817Z/`. The old named
volumes are retained as a rollback copy and are no longer mounted by these
stacks. Do not confuse removal of Docker metadata with deleting the host
DockerVolumes directories themselves.

The host launcher `Documents/workspace/Docker/jenkins/start.bash` now invokes
the persisted stack configuration (same script as `jenkins/config/start.sh`).
It refuses missing controller/agent identity instead of silently starting a
new Jenkins instance. Its normal recovery path uses existing images and does
not depend on the checkout still existing. Rebuild missing images from the
persisted Dockerfile with a bounded builder first.

After the destructive metadata test, GitHub webhook build #18 deployed
revision `45c58f81` successfully from the new workspace. Backend tests,
frontend/shared suites, backups, all routes and every imported media checksum
passed. It retained all 32 table fingerprints and 779 database rows. Evidence
and the completion report are in the private migration directory above.
