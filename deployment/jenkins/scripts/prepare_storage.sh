#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=/home/motuariki/Documents/DockerVolumes/notechondria
# Backing directories are independent of Docker volume metadata and checkout paths.
for volume in db_data static_data media_data logs_data gateway_config backups secrets; do
  mkdir -p "$ROOT/$volume"
done
if [[ ! -s "$ROOT/db_data/PG_VERSION" ]]; then
  echo 'Deployment blocked: Jenkins.Storage/database — persistent PostgreSQL directory is empty; migrate the existing cluster before deployment.' >&2
  exit 1
fi
