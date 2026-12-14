#!/usr/bin/env bash
set -Eeuo pipefail
free -h
nproc
docker ps --format '{{.Names}}' | wc -l
echo 'Run one capped build at a time. On timeout or OOM, stop and isolate the failing stage.'
if (( $(awk '/MemAvailable:/ {print $2}' /proc/meminfo) < 12000000 )); then
  echo 'Build blocked: Jenkins.Build/resources — less than 12 GB available for the 8 GiB worker.' >&2
  exit 1
fi

builder=notechondria-local
if ! docker buildx inspect "$builder" >/dev/null 2>&1; then
  docker buildx create --name "$builder" --driver docker-container \
    --driver-opt memory=8g,cpu-period=100000,cpu-quota=400000,default-load=true \
    --buildkitd-config deployment/jenkins/buildkitd.toml
fi
timeout 3m docker buildx inspect "$builder" --bootstrap
# Inspect effective cgroups. A daemon accepting the flags can still ignore them.
docker exec "buildx_buildkit_${builder}0" sh -ec '
  cd /sys/fs/cgroup
  cat memory.max cpu.max
  test "$(cat memory.max)" = 8589934592
  test "$(cat cpu.max)" = "400000 100000"
' || { echo 'Build blocked: Jenkins.Build/resources — required cgroup limits are missing.' >&2; exit 1; }
