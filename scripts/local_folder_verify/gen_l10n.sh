#!/usr/bin/env bash
# Generate ignored shared translations before building any of the apps.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../frontend/notechondria_shared"
flutter pub get --enforce-lockfile
flutter gen-l10n
