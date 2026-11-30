#!/bin/bash
# マイク権限のダイアログを正しく出すため、Info.plist 付きの .app にまとめる。
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="LiveSubtitle"
APP_DIR="build/${APP_NAME}.app"

swift build -c release --product "$APP_NAME"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS"
cp ".build/release/${APP_NAME}" "$APP_DIR/Contents/MacOS/${APP_NAME}"

cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>${APP_NAME}</string>
  <key>CFBundleIdentifier</key><string>local.live-subtitle</string>
  <key>CFBundleName</key><string>${APP_NAME}</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSMicrophoneUsageDescription</key><string>セッションの音声を文字起こしするためにマイクを使います。</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP_DIR"
echo "created: $APP_DIR"
