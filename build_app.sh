#!/bin/bash
set -e
cd "$(dirname "$0")"

swift build -c release

APP="Sebastian.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
mkdir -p "$APP/Contents/Resources"
cp .build/release/Sebastian "$APP/Contents/MacOS/Sebastian"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Sebastian</string>
    <key>CFBundleDisplayName</key><string>Sebastian</string>
    <key>CFBundleIdentifier</key><string>com.local.sebastian</string>
    <key>CFBundleVersion</key><string>1.0</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleExecutable</key><string>Sebastian</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSMicrophoneUsageDescription</key><string>Sebastian needs microphone access to hear your voice commands.</string>
    <key>NSSpeechRecognitionUsageDescription</key><string>Sebastian transcribes your speech on-device before sending the text to Claude.</string>
    <key>NSAppleEventsUsageDescription</key><string>Sebastian controls apps like Spotify and quits apps you ask it to close.</string>
    <key>NSScreenCaptureUsageDescription</key><string>Sebastian captures your screen so it can answer questions about what you see and point at on-screen elements.</string>
</dict>
</plist>
PLIST

xattr -cr "$APP"

# Ad-hoc code-sign with a STABLE identifier so macOS keeps Screen Recording /
# Accessibility / Microphone grants across rebuilds. Without this, every rebuild
# changes the app's identity and you'd have to re-grant permissions each time.
codesign --force --deep --sign - \
  --identifier "com.local.sebastian" \
  "$APP" 2>/dev/null && echo "Signed (ad-hoc)" || echo "codesign failed (continuing unsigned)"

echo "Built $APP"
