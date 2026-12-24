#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd -P)"

VERSION="0.1.0"
BUILD_NUMBER="1"
OUTPUT_DIR="dist"
ARCH="arm64"

usage() {
    cat <<'EOF'
Usage: scripts/bundle_app.sh [options]

Options:
  --version <version>       Bundle short version (default: 0.1.0)
  --build-number <number>   Bundle build number (default: 1)
  --output-dir <directory>  Output directory (default: dist)
  --arch <arm64|x86_64>     Build architecture (default: arm64)
  -h, --help                Show this help
EOF
}

die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)
            [[ $# -ge 2 ]] || die "--version requires a value"
            VERSION="$2"
            shift 2
            ;;
        --build-number)
            [[ $# -ge 2 ]] || die "--build-number requires a value"
            BUILD_NUMBER="$2"
            shift 2
            ;;
        --output-dir)
            [[ $# -ge 2 ]] || die "--output-dir requires a value"
            OUTPUT_DIR="$2"
            shift 2
            ;;
        --arch)
            [[ $# -ge 2 ]] || die "--arch requires a value"
            ARCH="$2"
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

case "$ARCH" in
    arm64|x86_64) ;;
    *) die "--arch must be arm64 or x86_64" ;;
esac

[[ "$VERSION" =~ ^[0-9A-Za-z][0-9A-Za-z.+-]*$ ]] || die "invalid version: $VERSION"
[[ "$BUILD_NUMBER" =~ ^[0-9]+$ ]] || die "build number must contain digits only: $BUILD_NUMBER"

INFO_PLIST_TEMPLATE="$PROJECT_ROOT/Resources/Info.plist"
[[ -f "$INFO_PLIST_TEMPLATE" ]] || die "missing Info.plist template: $INFO_PLIST_TEMPLATE"

cd "$PROJECT_ROOT"

swift build -c release --arch "$ARCH"
BIN_PATH="$(swift build -c release --arch "$ARCH" --show-bin-path)"
EXECUTABLE_PATH="$BIN_PATH/Plane2SurgeApp"
[[ -f "$EXECUTABLE_PATH" ]] || die "built executable not found: $EXECUTABLE_PATH"

mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR="$(cd -- "$OUTPUT_DIR" && pwd -P)"
APP_BUNDLE="$OUTPUT_DIR/Plane2Surge.app"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

install -m 755 "$EXECUTABLE_PATH" "$APP_BUNDLE/Contents/MacOS/Plane2SurgeApp"
cp "$INFO_PLIST_TEMPLATE" "$APP_BUNDLE/Contents/Info.plist"

APP_INFO_PLIST="$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP_INFO_PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP_INFO_PLIST"
plutil -lint "$APP_INFO_PLIST" >/dev/null

if [[ -f "$PROJECT_ROOT/Resources/AppIcon.icns" ]]; then
    cp "$PROJECT_ROOT/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
    /usr/libexec/PlistBuddy -c "Delete :CFBundleIconFile" "$APP_INFO_PLIST" >/dev/null 2>&1 || true
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP_INFO_PLIST"
    plutil -lint "$APP_INFO_PLIST" >/dev/null
else
    printf 'warning: missing app icon: %s\n' "$PROJECT_ROOT/Resources/AppIcon.icns" >&2
fi

strip -x "$APP_BUNDLE/Contents/MacOS/Plane2SurgeApp"

if [[ -n "${APPLE_SIGNING_IDENTITY:-}" ]]; then
    sign_args=(
        --force
        --deep
        --options runtime
        --timestamp
        --sign "$APPLE_SIGNING_IDENTITY"
    )
    if [[ -n "${APPLE_SIGNING_KEYCHAIN:-}" ]]; then
        sign_args+=(--keychain "$APPLE_SIGNING_KEYCHAIN")
    fi
    codesign "${sign_args[@]}" "$APP_BUNDLE"
    SIGNING_MODE="Developer ID"
else
    codesign --force --deep --sign - "$APP_BUNDLE"
    SIGNING_MODE="ad-hoc"
fi

codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

printf 'Created %s (%s signed)\n' "$APP_BUNDLE" "$SIGNING_MODE"
du -sh "$APP_BUNDLE"
