#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
# Preserve the operator's settings and secrets, including quoted multiline values.
# Only the private copy in the approved release workspace is modified.
output=${1:?workspace env required}
source_env=${2:?existing private env required}
test -s "$source_env" && [[ "$output" != "$source_env" ]] || exit 1
python3 - "$output" "$source_env" <<'PY'
import os
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

output, source = map(Path, sys.argv[1:])
version = Path("VERSION").read_text().strip()
commit = os.environ["GIT_COMMIT"]
if "v" + version != os.environ["RELEASE_TAG"] or not re.fullmatch(r"[a-f0-9]{40}", commit):
    sys.exit("Deployment blocked: Jenkins.Release/version — release identity changed")
tag = f'v{version}-jenkins.{os.environ["BUILD_NUMBER"]}'
lines = source.read_text().splitlines()
existing = dict(line.split("=", 1) for line in lines if "=" in line and not line.startswith("#"))
api = existing.get("FRONTEND_API_BASE_URL", "").strip().strip("\"'").rstrip("/")
if not api.startswith(("https://", "http://")) or api in ("http://localhost:9080", "http://localhost:9080/api/v1"):
    api = "http://localhost:" + existing.get("FRONTEND_HOST_PORT", "9060")
if not api.endswith("/api/v1"):
    api += "/v1" if api.endswith("/api") else "/api/v1"
values = {
    "APP_VERSION": version,
    "BACKEND_VERSION": version,
    "BACKEND_BUILD_COMMIT": commit,
    "BACKEND_BUILD_TIME": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "BACKEND_DEPLOY_TARGET": "jenkins",
    "DEPLOY_IMAGE_TAG": tag,
    "APP_IMAGE": f"trancezero/notechondria:{tag}",
    "NGINX_IMAGE": f"trancezero/nginx:{tag}",
    "DJANGO_PRODUCTION_STATIC_ROOT": "/home/staticfiles/",
    "DJANGO_PRODUCTION_MEDIA_ROOT": "/home/mediafiles/",
    "FRONTEND_API_BASE_URL": api,
    "DB_AUTO_REINIT_IF_MISMATCH": "False",
}
keep = [line for line in lines if line.split("=", 1)[0].strip() not in values]
output.write_text("\n".join(keep + [f"{k}={v}" for k, v in values.items()]) + "\n")
PY
chmod 600 "$output"
