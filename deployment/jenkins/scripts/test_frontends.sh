#!/usr/bin/env bash
set -Eeuo pipefail

# Reuse dependency layers only. Every verification must execute the suites.
suite() {
  local stage=$1
  shift
  timeout 28m docker buildx build --progress=plain --target "$stage" \
    --no-cache-filter "$stage" --output type=cacheonly "$@" frontend
}
suite shared_test
suite opfs
for app in editor_app planner_app portal_app; do
  suite frontend_test --build-arg "APP=$app"
done
