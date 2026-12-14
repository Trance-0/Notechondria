#!/usr/bin/env bash
set -Eeuo pipefail
version=$(tr -d '[:space:]' < VERSION)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
mkdir -p artifacts verification/contract_responses
image="notechondria-backend-check:${GIT_COMMIT:?}"
timeout 20m docker buildx build --target builder --progress=plain --load -t "$image" \
  --build-arg GIT_COMMIT="$GIT_COMMIT" -f backend/Dockerfile .

# No deployment env, host media or network. Run against the image as built.
timeout 15m docker run --rm --memory=2g --cpus=2 --network=none \
  --user "$(id -u):$(id -g)" -e HOME=/tmp -e PYTHONDONTWRITEBYTECODE=1 \
  -e DJANGO_SETTINGS_MODULE=notechondria.settings_test -e PYTHONPATH=/home/notechondria \
  -v "$PWD/verification/contract_responses:/home/notechondria/build/contract_responses" \
  -v "$PWD/deployment/jenkins/scripts:/checks:ro" \
  -v "$PWD/cli:/cli:ro" -v "$PWD/artifacts:/artifacts" --entrypoint sh "$image" -ec '
    test "$(cat /sys/fs/cgroup/memory.max)" = 2147483648
    cp /home/SOURCE_SHA256 /artifacts/backend.sha256
    python manage.py makemigrations --check --dry-run
    python manage.py test
    python - <<PY
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED
from courses.course_package import starter_files
version = Path("/home/VERSION").read_text().strip()
with ZipFile(f"/artifacts/notechondria-course-template-v{version}.zip", "w", ZIP_DEFLATED) as archive:
    for path, text in starter_files().items():
        archive.writestr(path, text)
PY
    cd /cli
    python -m unittest discover -s tests -v
    cd /checks
    python -m unittest test_release -v
  '
timeout 5m docker buildx build --progress=plain --target packages \
  -f deployment/jenkins/Dockerfile --output type=local,dest=artifacts .
test -s "artifacts/notechondria_mcp-$version-py3-none-any.whl"
test -s "artifacts/notechondria_mcp-$version.tar.gz"
