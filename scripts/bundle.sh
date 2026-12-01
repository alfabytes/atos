#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "Building TokenUsage (release)..."
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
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

cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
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
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

# Build AppIcon.icns from assets/icon.svg when macOS thumbnailing tools are available
if [[ -f "$ROOT_DIR/assets/icon.svg" ]] && command -v qlmanage >/dev/null 2>&1 && command -v sips >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
  TMP_ICON_DIR="$(mktemp -d)"
  trap 'rm -rf "$TMP_ICON_DIR"' EXIT
  if qlmanage -t -s 1024 -o "$TMP_ICON_DIR" "$ROOT_DIR/assets/icon.svg" >/dev/null 2>&1; then
    PNG_SRC="$TMP_ICON_DIR/icon.svg.png"
    if [[ -f "$PNG_SRC" ]]; then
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
fi

codesign --force --deep --sign - "$APP_DIR"

echo ""
echo "Built: $APP_DIR"
echo "Run:     open \"$APP_DIR\""
echo "Install: cp -R \"$APP_DIR\" /Applications/TokenUsage.app"
