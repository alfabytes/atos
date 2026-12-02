#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

SKIP_BUNDLE=0
BUNDLE_ARGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-bundle)
      SKIP_BUNDLE=1
      shift
      ;;
    --universal)
      BUNDLE_ARGS+=("$1")
      shift
      ;;
    --version)
      BUNDLE_ARGS+=("$1" "$2")
      shift 2
      ;;
    -h|--help)
      cat <<'USAGE'
Usage: ./scripts/dmg.sh [options]

Options:
  --universal         Build a Universal macOS .dmg (arm64 + x86_64)
  --version <ver>     Override app/DMG version (default: 1.0.0)
  --skip-bundle       Package existing build/ATOS.app without rebuilding
  -h, --help          Show this help message
USAGE
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

if [[ "$SKIP_BUNDLE" -eq 0 ]]; then
  if [[ ${#BUNDLE_ARGS[@]} -gt 0 ]]; then
    "$ROOT_DIR/scripts/bundle.sh" "${BUNDLE_ARGS[@]}"
  else
    "$ROOT_DIR/scripts/bundle.sh"
  fi
fi

APP_DIR="$ROOT_DIR/build/ATOS.app"
EXECUTABLE="$APP_DIR/Contents/MacOS/ATOS"
PLIST="$APP_DIR/Contents/Info.plist"

if [[ ! -d "$APP_DIR" || ! -x "$EXECUTABLE" || ! -f "$PLIST" ]]; then
  echo "Error: $APP_DIR is missing or incomplete. Run ./scripts/bundle.sh first." >&2
  exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")"
ARCHS="$(lipo -archs "$EXECUTABLE")"
if [[ "$ARCHS" == *"arm64"* && "$ARCHS" == *"x86_64"* ]]; then
  ARCH_TAG="universal"
else
  ARCH_TAG="${ARCHS// /-}"
fi

DMG_NAME="ATOS-${VERSION}-${ARCH_TAG}.dmg"
DMG_PATH="$ROOT_DIR/build/$DMG_NAME"
SHA_PATH="${DMG_PATH}.sha256"

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

ditto "$APP_DIR" "$STAGE_DIR/ATOS.app"
ln -s /Applications "$STAGE_DIR/Applications"

if [[ -f "$APP_DIR/Contents/Resources/AppIcon.icns" ]]; then
  cp "$APP_DIR/Contents/Resources/AppIcon.icns" "$STAGE_DIR/.VolumeIcon.icns"
  if command -v SetFile >/dev/null 2>&1; then
    SetFile -a C "$STAGE_DIR" || true
  fi
fi

rm -f "$DMG_PATH" "$SHA_PATH"

echo "Creating $DMG_NAME..."
hdiutil create \
  -volname "ATOS" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH"

hdiutil verify "$DMG_PATH"

(
  cd "$ROOT_DIR/build"
  shasum -a 256 "$DMG_NAME" > "${DMG_NAME}.sha256"
)

echo ""
echo "Packaged: $DMG_PATH"
echo "Checksum: $SHA_PATH"
cat "$SHA_PATH"
