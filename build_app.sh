#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="macOS Cleaner"
EXEC_NAME="macOSCleaner"
APP_DIR="$ROOT_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "Building $APP_NAME.app..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cat > "$CONTENTS_DIR/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>macOSCleaner</string>
    <key>CFBundleIdentifier</key>
    <string>com.nazmul.macos-cleaner</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>macOS Cleaner</string>
    <key>CFBundleDisplayName</key>
    <string>macOS Cleaner</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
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

swiftc \
  -O \
  -swift-version 5 \
  -parse-as-library \
  -target arm64-apple-macosx13.0 \
  -framework SwiftUI \
  -framework AppKit \
  -o "$MACOS_DIR/$EXEC_NAME" \
  "$ROOT_DIR/Sources/Models.swift" \
  "$ROOT_DIR/Sources/Scanner.swift" \
  "$ROOT_DIR/Sources/Cleaner.swift" \
  "$ROOT_DIR/Sources/MacCleanViewModel.swift" \
  "$ROOT_DIR/Sources/ContentView.swift" \
  "$ROOT_DIR/Sources/MacCleanApp.swift"

codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true

echo "Built: $APP_DIR"
