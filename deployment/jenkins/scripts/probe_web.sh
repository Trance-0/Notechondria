#!/usr/bin/env bash
set -Eeuo pipefail
mkdir -p verification site
network=none
if [[ "${1:-}" == --base ]]; then network=host; fi
timeout 8m docker run --rm --cpus=3 --memory=3g --shm-size=512m --network="$network" \
  --user "$(id -u):$(id -g)" \
  -v "$PWD/VERSION:/src/VERSION:ro" \
  -v "$PWD/deployment/jenkins/scripts:/src/deployment/jenkins/scripts:ro" \
  -v "$PWD/site:/src/site:ro" \
  -v "$PWD/verification:/src/verification" notechondria-chromium:1 "$@"
