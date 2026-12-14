#!/bin/bash
# Build the app and package it as a drag-to-Applications DMG plus a ZIP archive.
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$PROJECT_DIR/Info.plist")"
OUTPUT_DIR="${OUTPUT_DIR:-$PROJECT_DIR/dist}"
APP="$OUTPUT_DIR/$APP_NAME.app"
SKIP_BUILD=0
NOTARIZE=0

for argument in "$@"; do
    case "$argument" in
        --skip-build) SKIP_BUILD=1 ;;
        --notarize) NOTARIZE=1 ;;
        *) echo "Unknown argument: $argument" >&2; exit 2 ;;
    esac
done

if [[ "$SKIP_BUILD" == "0" ]]; then
    bash "$PROJECT_DIR/scripts/build.sh"
fi

if [[ ! -d "$APP" ]]; then
    echo "Missing app bundle: $APP" >&2
    exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
ARCH="$(lipo -archs "$APP/Contents/MacOS/Shiguang" | tr ' ' '-')"
BASENAME="$APP_NAME-${VERSION}-${ARCH}"
DMG="$OUTPUT_DIR/${BASENAME}.dmg"
ZIP="$OUTPUT_DIR/${BASENAME}.zip"

echo "Packaging $APP_NAME ${VERSION} (${BUILD_NUMBER}) for ${ARCH}"

if [[ "$NOTARIZE" == "1" ]]; then
    : "${APPLE_ID:?APPLE_ID is required for notarization}"
    : "${APPLE_TEAM_ID:?APPLE_TEAM_ID is required for notarization}"
    : "${APPLE_APP_SPECIFIC_PASSWORD:?APPLE_APP_SPECIFIC_PASSWORD is required for notarization}"
    NOTARY_ZIP="$(mktemp -d)/$APP_NAME.zip"
    ditto -c -k --keepParent "$APP" "$NOTARY_ZIP"
    xcrun notarytool submit "$NOTARY_ZIP" \
        --apple-id "$APPLE_ID" \
        --team-id "$APPLE_TEAM_ID" \
        --password "$APPLE_APP_SPECIFIC_PASSWORD" \
        --wait
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP"
fi

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pawshot-dmg.XXXXXX")"
RAW_DMG="$STAGING_DIR/raw.dmg"
MOUNT_DIR="$STAGING_DIR/mnt"
mkdir -p "$MOUNT_DIR"
cleanup() {
    if mount | grep -Fq " on $MOUNT_DIR "; then
        hdiutil detach "$MOUNT_DIR" -force >/dev/null 2>&1 || true
    fi
    rm -rf "$STAGING_DIR"
}
trap cleanup EXIT

# Build from a blank APFS UDIF image rather than `hdiutil create -srcfolder -fs HFS+`,
# which can emit images that `hdiutil attach` rejects as corrupt on macOS 15 runners.
APP_KB="$(du -sk "$APP" | awk '{print $1}')"
SIZE_MB=$(( (APP_KB / 1024) + 32 ))

rm -f "$DMG" "$ZIP"
hdiutil create \
    -size "${SIZE_MB}m" \
    -fs APFS \
    -volname "$APP_NAME ${VERSION}" \
    -type UDIF \
    -ov \
    "$RAW_DMG" >/dev/null
hdiutil attach "$RAW_DMG" -mountpoint "$MOUNT_DIR" -nobrowse >/dev/null
ditto "$APP" "$MOUNT_DIR/$APP_NAME.app"
ln -s /Applications "$MOUNT_DIR/Applications"
sync
for attempt in 1 2 3 4 5; do
    if hdiutil detach "$MOUNT_DIR" >/dev/null 2>&1; then
        break
    fi
    if [[ "$attempt" -eq 5 ]]; then
        hdiutil detach "$MOUNT_DIR" -force >/dev/null
    else
        sleep 1
    fi
done
hdiutil convert "$RAW_DMG" -format UDZO -imagekey zlib-level=9 -ov -o "$DMG" >/dev/null
hdiutil verify "$DMG" >/dev/null

ditto -c -k --keepParent "$APP" "$ZIP"

(
    cd "$OUTPUT_DIR"
    shasum -a 256 "${BASENAME}.dmg" "${BASENAME}.zip" > "${BASENAME}.sha256"
)

echo "Created:"
echo "  $DMG"
echo "  $ZIP"
echo "  $OUTPUT_DIR/${BASENAME}.sha256"
