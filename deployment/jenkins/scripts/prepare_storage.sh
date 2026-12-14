#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=/home/motuariki/Documents/DockerVolumes/notechondria
# Backing directories are independent of Docker volume metadata and checkout paths.
for volume in db_data static_data media_data logs_data gateway_config backups secrets; do
  mkdir -p "$ROOT/$volume"
done
# The native Jenkins user cannot read PostgreSQL's private directory. Check
# the same marker in the running service without changing filesystem ACLs.
if [[ ! -s "$ROOT/db_data/PG_VERSION" ]]; then
  db=$(docker ps -q --filter label=com.docker.compose.project=notechondria --filter label=com.docker.compose.service=db)
  if [[ -n "$db" ]] && docker exec "$db" test -s /var/lib/postgresql/data/PG_VERSION; then
    exit 0
  fi
  echo 'Deployment blocked: Jenkins.Storage/database — persistent PostgreSQL directory is empty; migrate the existing cluster before deployment.' >&2
  exit 1
fi
