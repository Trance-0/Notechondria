#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR=${1:-$(pwd)}
ENV_PATH=${2:-$PROJECT_DIR/.env}
export ENV_FILE_PATH="$ENV_PATH"
TIMEOUT_SECONDS=${3:-300}

if [[ ! -f "$ENV_PATH" ]]; then
  echo "Env file not found: $ENV_PATH"
  exit 1
fi

cd "$PROJECT_DIR/backend"

wait_for_db() {
  local start_time
  start_time=$(date +%s)

  docker compose --env-file "$ENV_PATH" up -d db

  while true; do
    if docker compose --env-file "$ENV_PATH" exec -T db sh -lc 'pg_isready -U "$POSTGRES_USER" -d "$POSTGRES_DB"' >/dev/null 2>&1; then
      return 0
    fi

    if [[ $(( $(date +%s) - start_time )) -ge "$TIMEOUT_SECONDS" ]]; then
      echo "Timed out waiting for database readiness after ${TIMEOUT_SECONDS}s"
      return 1
    fi

    sleep 2
  done
}

db_auth_works() {
  docker compose --env-file "$ENV_PATH" exec -T db sh -lc 'PGPASSWORD="$POSTGRES_PASSWORD" psql -h 127.0.0.1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc "select 1"' >/dev/null 2>&1
}

if ! wait_for_db; then
  docker compose --env-file "$ENV_PATH" logs --tail=200 db || true
  exit 1
fi

if db_auth_works; then
  echo "Database is reachable with the configured credentials."
  exit 0
fi

echo "Deployment blocked: Jenkins.Database/auth — restore credentials matching the persistent PostgreSQL cluster." >&2
exit 1
