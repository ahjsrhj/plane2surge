#!/usr/bin/env bash

set -euo pipefail

APP_PATH=""
VERSION=""
ARCH=""
OUTPUT_DIR="dist"

usage() {
    cat <<'EOF'
Usage: scripts/package_release.sh --app <path> --version <version> --arch <arch> [options]

Options:
  --app <path>              Path to the signed Plane2Surge.app
  --version <version>       Release version without a leading v
  --arch <arch>             Release architecture (for example arm64)
  --output-dir <directory>  Output directory (default: dist)
  -h, --help                Show this help
EOF
}

die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --app)
            [[ $# -ge 2 ]] || die "--app requires a value"
            APP_PATH="$2"
            shift 2
            ;;
        --version)
            [[ $# -ge 2 ]] || die "--version requires a value"
            VERSION="$2"
            shift 2
            ;;
        --arch)
            [[ $# -ge 2 ]] || die "--arch requires a value"
            ARCH="$2"
            shift 2
            ;;
        --output-dir)
            [[ $# -ge 2 ]] || die "--output-dir requires a value"
            OUTPUT_DIR="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "unknown argument: $1"
            ;;
    esac
done

[[ -n "$APP_PATH" ]] || die "--app is required"
[[ -n "$VERSION" ]] || die "--version is required"
[[ -n "$ARCH" ]] || die "--arch is required"

[[ "$VERSION" =~ ^[0-9A-Za-z][0-9A-Za-z.+-]*$ ]] || die "invalid version: $VERSION"
[[ "$ARCH" =~ ^[0-9A-Za-z._-]+$ ]] || die "invalid architecture: $ARCH"

[[ -d "$APP_PATH" ]] || die "app bundle not found: $APP_PATH"
APP_PARENT="$(cd -- "$(dirname -- "$APP_PATH")" && pwd -P)"
APP_PATH="$APP_PARENT/$(basename -- "$APP_PATH")"

mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR="$(cd -- "$OUTPUT_DIR" && pwd -P)"

ARTIFACT_BASENAME="Plane2Surge-v${VERSION}-macos-${ARCH}"
ZIP_NAME="${ARTIFACT_BASENAME}.zip"
DMG_NAME="${ARTIFACT_BASENAME}.dmg"
CHECKSUM_NAME="SHA256SUMS.txt"

ZIP_PATH="$OUTPUT_DIR/$ZIP_NAME"
DMG_PATH="$OUTPUT_DIR/$DMG_NAME"
CHECKSUM_PATH="$OUTPUT_DIR/$CHECKSUM_NAME"

rm -f "$ZIP_PATH" "$DMG_PATH" "$CHECKSUM_PATH"

ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$ZIP_PATH"

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/plane2surge-dmg.XXXXXX")"
cleanup() {
    rm -rf "$STAGING_DIR"
}
trap cleanup EXIT

ditto "$APP_PATH" "$STAGING_DIR/Plane2Surge.app"
ln -s /Applications "$STAGING_DIR/Applications"
hdiutil create \
    -volname "Plane2Surge ${VERSION}" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

(
    cd "$OUTPUT_DIR"
    shasum -a 256 "$ZIP_NAME" "$DMG_NAME" > "$CHECKSUM_NAME"
)

printf 'Created release artifacts in %s\n' "$OUTPUT_DIR"
du -sh "$ZIP_PATH" "$DMG_PATH"
