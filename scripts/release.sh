#!/bin/bash
set -euo pipefail

# Clipbara one-command release script (invoked by `make release v=X.Y.Z`)

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
INFO_PLIST="${PROJECT_DIR}/Clipbara/Info.plist"
INFO_MAS_PLIST="${PROJECT_DIR}/Clipbara/Info-MAS.plist"

VERSION="${1:-}"
NOTES="${2:-}"
SKIP_TEST="${SKIP_TEST:-0}"

if [ -z "${VERSION}" ]; then
    echo "ERROR: missing version. Usage: make release v=1.5.7"
    exit 1
fi

if ! [[ "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "ERROR: invalid version '${VERSION}' (expected semantic version like 1.5.7)"
    exit 1
fi

cd "${PROJECT_DIR}"

TAG="v${VERSION}"
if git rev-parse "${TAG}" >/dev/null 2>&1; then
    echo "ERROR: git tag '${TAG}' already exists"
    exit 1
fi

if ! command -v gh >/dev/null 2>&1; then
    echo "ERROR: GitHub CLI (gh) is not installed. Run: brew install gh"
    exit 1
fi

CURRENT_VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "${INFO_PLIST}")
CURRENT_BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "${INFO_PLIST}")
NEXT_BUILD=$((CURRENT_BUILD + 1))

echo "==> Releasing Clipbara ${CURRENT_VERSION} (${CURRENT_BUILD}) -> ${VERSION} (${NEXT_BUILD})"

# 1. Run unit tests first
if [ "${SKIP_TEST}" != "1" ]; then
    echo "==> Running unit tests..."
    make test
else
    echo "==> Skipping unit tests (SKIP_TEST=1)"
fi

# 2. Bump Info.plist & Info-MAS.plist
echo "==> Updating version to ${VERSION} (build ${NEXT_BUILD})..."
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION}" "${INFO_PLIST}"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${NEXT_BUILD}" "${INFO_PLIST}"

if [ -f "${INFO_MAS_PLIST}" ]; then
    MAS_BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "${INFO_MAS_PLIST}")
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION}" "${INFO_MAS_PLIST}"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $((MAS_BUILD + 1))" "${INFO_MAS_PLIST}"
fi

# 3. Build Release DMG (includes xcodegen, archive, inside-out codesign, DMG verification)
echo "==> Building Release DMG..."
bash "${SCRIPT_DIR}/build-release.sh"

DMG_PATH="${PROJECT_DIR}/build/Clipbara-${VERSION}.dmg"
if [ ! -f "${DMG_PATH}" ]; then
    echo "ERROR: expected DMG not found at ${DMG_PATH}"
    exit 1
fi

SHA256=$(shasum -a 256 "${DMG_PATH}" | awk '{print $1}')

# 4. Commit version bump, tag, and push
echo "==> Committing and tagging ${TAG}..."
git add "${INFO_PLIST}"
[ -f "${INFO_MAS_PLIST}" ] && git add "${INFO_MAS_PLIST}"
[ -f "${PROJECT_DIR}/appcast.xml" ] && git add "${PROJECT_DIR}/appcast.xml"
git commit -m "chore: release ${TAG}"
git tag -a "${TAG}" -m "Release ${TAG}"

echo "==> Pushing commit and tag to origin..."
git push origin HEAD
git push origin "${TAG}"

# 5. Create GitHub Release & upload DMG
echo "==> Creating GitHub Release ${TAG}..."
if [ -n "${NOTES}" ]; then
    gh release create "${TAG}" "${DMG_PATH}" \
        --title "Clipbara ${TAG}" \
        --notes "${NOTES}"
else
    gh release create "${TAG}" "${DMG_PATH}" \
        --title "Clipbara ${TAG}" \
        --generate-notes
fi

echo ""
echo "==> Release ${TAG} published!"
echo "    DMG:    ${DMG_PATH}"
echo "    SHA256: ${SHA256}"
