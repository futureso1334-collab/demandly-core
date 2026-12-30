#!/usr/bin/env bash
set -euo pipefail

# Vercel build for the Flutter Web frontend.
# The backend and database remain external and are never modified here.
FLUTTER_VERSION_CHANNEL="stable"
FLUTTER_HOME="${HOME}/.cache/flutter-sdk"

if ! command -v git >/dev/null 2>&1; then
  echo "ERROR: git is required to install Flutter." >&2
  exit 1
fi

if [ ! -x "${FLUTTER_HOME}/bin/flutter" ]; then
  mkdir -p "$(dirname "${FLUTTER_HOME}")"
  git clone --depth 1 --branch "${FLUTTER_VERSION_CHANNEL}" https://github.com/flutter/flutter.git "${FLUTTER_HOME}"
fi

export PATH="${FLUTTER_HOME}/bin:${PATH}"
export CI=true
export FLUTTER_SUPPRESS_ANALYTICS=true
git config --global --add safe.directory "${FLUTTER_HOME}" || true

flutter --version
flutter config --enable-web
flutter pub get
echo "Starting Flutter Web release build..."
flutter build web --release --no-pub --no-wasm-dry-run \
  --dart-define=API_MODE=real \
  --dart-define=API_BASE_URL=https://demandly-core.onrender.com/api/v1

test -s build/web/index.html
echo "Flutter Web build verified: build/web/index.html"
