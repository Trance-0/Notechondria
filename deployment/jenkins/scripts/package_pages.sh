#!/usr/bin/env bash
set -Eeuo pipefail
version=$(tr -d '[:space:]' < VERSION)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$GIT_COMMIT" =~ ^[a-f0-9]{40}$ ]]
root=site/Notechondria
scripts=deployment/jenkins/scripts
mkdir -p "$root" artifacts
timeout 7m docker buildx build --progress=plain --load --target chromium -t notechondria-chromium:1 frontend
for app in editor planner portal; do
  timeout 30m docker buildx build --progress=plain --target web_bundle \
    --build-arg APP="${app}_app" --build-arg APP_VERSION="$version" \
    --build-arg APP_BASE_HREF="/Notechondria/$app/" \
    --output type=local,dest="$root/$app" frontend
  bundle="$root/$app/main.dart.js"
  grep -qF "$version" "$bundle"
  if grep -Eq 'notechondria-opfs-test-hook-|opfs_test_hook' "$bundle"; then
    echo "Release blocked: Jenkins.Test/web — $app contains the browser storage test hook." >&2
    exit 1
  fi
done
bash "$scripts/probe_web.sh"
timeout 5m docker buildx build --progress=plain --target docs \
  -f deployment/jenkins/Dockerfile --output type=local,dest="$root/docs" .
test -s "$root/docs/versions/$version.html"
cp deployment/jenkins/index.html "$root/"
printf '{"version":"%s","commit":"%s","build":"%s"}\n' \
  "$version" "$GIT_COMMIT" "$BUILD_NUMBER" > "$root/release.json"
tar --dereference -C "$root" -czf "artifacts/notechondria-pages-v$version.tar.gz" .
(cd artifacts && sha256sum *.whl *.tar.gz *.zip > SHA256SUMS)
