#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=/home/motuariki/Documents/DockerVolumes/jenkins
if [[ ! -s "$ROOT/jenkins_home/config.xml" || ! -s "$ROOT/agent_home/agent.secret" ]]; then
  echo 'Jenkins not started: Jenkins.Storage/recovery — controller data or agent identity is missing; restore persistent folders from backup first.' >&2
  exit 1
fi
if ! docker image inspect local/jenkins-docker-agent:2 >/dev/null 2>&1; then
  echo 'Jenkins not started: Jenkins.Storage/image — rebuild the agent from the persisted Dockerfile.agent using a bounded builder before starting.' >&2
  exit 1
fi
exec docker compose -f "$ROOT/config/compose.yaml" up -d --no-build
