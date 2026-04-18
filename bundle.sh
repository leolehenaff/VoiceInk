#!/bin/bash
set -euo pipefail

APP_NAME="VoiceInk"
BUILD_DIR=".build/release"
APP_BUNDLE="${APP_NAME}.app"
BUNDLE_ID="com.leolehenaff.VoiceInk"
SIGNING_IDENTITY="${SIGNING_IDENTITY:-}"

find_signing_identity() {
  if [[ -n "${SIGNING_IDENTITY}" ]]; then
    echo "${SIGNING_IDENTITY}"
    return 0
  fi

  local identities
  identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"

  while IFS= read -r line; do
    if [[ "${line}" == *"Apple Development:"* ]]; then
      echo "${line}" | sed -E 's/.*"([^"]+)".*/\1/'
      return 0
    fi
  done <<< "${identities}"

  while IFS= read -r line; do
    if [[ "${line}" == *"Developer ID Application:"* ]]; then
      echo "${line}" | sed -E 's/.*"([^"]+)".*/\1/'
      return 0
    fi
  done <<< "${identities}"

  return 1
}

require_signing_identity() {
  local identity
  if ! identity="$(find_signing_identity)"; then
    cat <<'EOF' >&2
Error: no valid macOS code signing identity found.

VoiceInk must be signed with a stable identity so macOS/TCC can persist Accessibility and Microphone permissions across builds.

Expected identities:
  - Apple Development: for local development
  - Developer ID Application: for distribution

Fix:
  1. Open Xcode > Settings > Accounts and sign in with your Apple Developer account
  2. Create or download an "Apple Development" certificate for this Mac
  3. Re-run ./bundle.sh

Optional:
  - Override the identity explicitly:
      SIGNING_IDENTITY="Apple Development: Your Name (TEAMID)" ./bundle.sh
EOF
    exit 1
  fi

  SIGNING_IDENTITY="${identity}"
}

echo "→ Building ${APP_NAME} (release)…"
swift build -c release

echo "→ Assembling ${APP_BUNDLE}…"
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${BUILD_DIR}/${APP_NAME}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
cp "Resources/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"

require_signing_identity
echo "→ Signing with ${SIGNING_IDENTITY}…"
codesign --force --sign "${SIGNING_IDENTITY}" --identifier "${BUNDLE_ID}" "${APP_BUNDLE}"

echo "✓ ${APP_BUNDLE} created. Run: open ${APP_BUNDLE}"
