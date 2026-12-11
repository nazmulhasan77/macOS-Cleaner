#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="macOS Cleaner"
EXEC_NAME="macOSCleaner"
APP_DIR="$ROOT_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

UNIVERSAL=0
CREATE_DMG=0
CREATE_ZIP=0
APP_VERSION="1.0.0"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --universal) UNIVERSAL=1 ;;
    --dmg)       CREATE_DMG=1 ;;
    --zip)       CREATE_ZIP=1 ;;
    --version)
      shift
      APP_VERSION="${1#v}"
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
  shift
done

SWIFT_FILES=(
  "$ROOT_DIR/Sources/Models.swift"
  "$ROOT_DIR/Sources/Scanner.swift"
  "$ROOT_DIR/Sources/Cleaner.swift"
  "$ROOT_DIR/Sources/MacCleanViewModel.swift"
  "$ROOT_DIR/Sources/ContentView.swift"
  "$ROOT_DIR/Sources/MacCleanApp.swift"
)

echo "Building $APP_NAME.app (v$APP_VERSION, universal=$UNIVERSAL)..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>$EXEC_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>com.nazmul.macos-cleaner</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$APP_VERSION</string>
    <key>CFBundleVersion</key>
    <string>$APP_VERSION</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSDesktopFolderUsageDescription</key>
    <string>macOS Cleaner scans Desktop for large files, node_modules, and Python virtual environments.</string>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>macOS Cleaner scans Documents for large files and project dependencies.</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>macOS Cleaner scans Downloads for large installers and archives.</string>
</dict>
</plist>
EOF

compile_arch() {
  local target_arch="$1"
  local out_bin="$2"
  swiftc \
    -O \
    -swift-version 5 \
    -parse-as-library \
    -target "${target_arch}-apple-macosx13.0" \
    -framework SwiftUI \
    -framework AppKit \
    -o "$out_bin" \
    "${SWIFT_FILES[@]}"
}

if [[ "$UNIVERSAL" -eq 1 ]]; then
  TMP_DIR="$(mktemp -d)"
  compile_arch "arm64" "$TMP_DIR/${EXEC_NAME}_arm64"
  compile_arch "x86_64" "$TMP_DIR/${EXEC_NAME}_x86_64"
  lipo -create "$TMP_DIR/${EXEC_NAME}_arm64" "$TMP_DIR/${EXEC_NAME}_x86_64" -output "$MACOS_DIR/$EXEC_NAME"
  rm -rf "$TMP_DIR"
else
  HOST_ARCH="$(uname -m)"
  compile_arch "$HOST_ARCH" "$MACOS_DIR/$EXEC_NAME"
fi

if [[ -f "$ROOT_DIR/Assets/AppIcon.icns" ]]; then
  cp "$ROOT_DIR/Assets/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true
touch "$APP_DIR"
echo "Built: $APP_DIR"
file "$MACOS_DIR/$EXEC_NAME"

if [[ "$CREATE_ZIP" -eq 1 ]]; then
  ZIP_PATH="$ROOT_DIR/macOS-Cleaner.app.zip"
  rm -f "$ZIP_PATH"
  ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"
  echo "Created: $ZIP_PATH"
fi

if [[ "$CREATE_DMG" -eq 1 ]]; then
  DMG_PATH="$ROOT_DIR/macOS-Cleaner.dmg"
  STAGING_DIR="$(mktemp -d)"
  rm -f "$DMG_PATH"
  cp -R "$APP_DIR" "$STAGING_DIR/"
  ln -s /Applications "$STAGING_DIR/Applications"
  hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH" >/dev/null
  rm -rf "$STAGING_DIR"
  echo "Created: $DMG_PATH"
fi
