#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

UNIVERSAL=0
BUILD_DMG=0
APP_VERSION="${APP_VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --universal)
      UNIVERSAL=1
      shift
      ;;
    --dmg)
      BUILD_DMG=1
      shift
      ;;
    --version)
      APP_VERSION="$2"
      shift 2
      ;;
    -h|--help)
      cat <<'USAGE'
Usage: ./scripts/bundle.sh [options]

Options:
  --universal         Build a Universal macOS binary (arm64 + x86_64)
  --dmg               Also package build/TokenUsage.app into a .dmg via scripts/dmg.sh
  --version <ver>     Override CFBundleShortVersionString (default: 1.0.0)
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

BUILD_ARGS=(-c release)
if [[ "$UNIVERSAL" -eq 1 ]]; then
  BUILD_ARGS+=(--arch arm64 --arch x86_64)
  echo "Building TokenUsage (release, universal arm64 + x86_64)..."
else
  echo "Building TokenUsage (release)..."
fi

swift build "${BUILD_ARGS[@]}"

BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
EXECUTABLE="$BIN_DIR/TokenUsage"

if [[ ! -x "$EXECUTABLE" ]]; then
  echo "Error: release executable not found at $EXECUTABLE" >&2
  exit 1
fi

APP_DIR="$ROOT_DIR/build/TokenUsage.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$EXECUTABLE" "$APP_DIR/Contents/MacOS/TokenUsage"
chmod +x "$APP_DIR/Contents/MacOS/TokenUsage"

cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>Token Usage</string>
  <key>CFBundleExecutable</key>
  <string>TokenUsage</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.tokenusage.app</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Token Usage</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${APP_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUMBER}</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

# Build AppIcon.icns from assets/icon.png (preferred) or assets/icon.svg
if command -v sips >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
  TMP_ICON_DIR="$(mktemp -d)"
  trap 'rm -rf "$TMP_ICON_DIR"' EXIT
  PNG_SRC=""
  if [[ -f "$ROOT_DIR/assets/icon.png" ]]; then
    PNG_SRC="$ROOT_DIR/assets/icon.png"
  elif [[ -f "$ROOT_DIR/assets/icon.svg" ]] && command -v qlmanage >/dev/null 2>&1; then
    if qlmanage -t -s 1024 -o "$TMP_ICON_DIR" "$ROOT_DIR/assets/icon.svg" >/dev/null 2>&1; then
      PNG_SRC="$TMP_ICON_DIR/icon.svg.png"
    fi
  fi

  if [[ -n "$PNG_SRC" && -f "$PNG_SRC" ]]; then
    ICONSET="$TMP_ICON_DIR/AppIcon.iconset"
    mkdir -p "$ICONSET"
    for size in 16 32 128 256 512; do
      double=$((size * 2))
      sips -z "$size" "$size" "$PNG_SRC" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null 2>&1 || true
      sips -z "$double" "$double" "$PNG_SRC" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null 2>&1 || true
    done
    iconutil -c icns "$ICONSET" -o "$APP_DIR/Contents/Resources/AppIcon.icns" >/dev/null 2>&1 || true
  fi
fi

if [[ "$CODESIGN_IDENTITY" == "-" ]]; then
  codesign --force --deep --sign - "$APP_DIR"
else
  codesign --force --deep --options runtime --timestamp --sign "$CODESIGN_IDENTITY" "$APP_DIR"
fi

codesign --verify --deep --strict "$APP_DIR"

echo ""
echo "Built: $APP_DIR (v${APP_VERSION})"
echo "Run:     open \"$APP_DIR\""
echo "Install: cp -R \"$APP_DIR\" /Applications/TokenUsage.app"

if [[ "$BUILD_DMG" -eq 1 ]]; then
  "$ROOT_DIR/scripts/dmg.sh" --skip-bundle
fi
