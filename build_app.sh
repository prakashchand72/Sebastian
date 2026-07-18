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

# Code-sign with a STABLE self-signed identity so macOS keeps Screen Recording /
# Accessibility / Microphone grants across rebuilds. A self-signed cert (created
# once in the login keychain) gives a stable designated requirement based on the
# cert — unlike an ad-hoc signature whose hash changes every build and silently
# invalidates the grant. Falls back to ad-hoc if the cert isn't present.
CERT_NAME="Sebastian Local Signing"
if security find-identity -p codesigning 2>/dev/null | grep -q "$CERT_NAME"; then
  codesign --force --deep --sign "$CERT_NAME" --identifier "com.local.sebastian" "$APP" \
    && echo "Signed (stable cert)" || echo "cert sign failed"
else
  codesign --force --deep --sign - --identifier "com.local.sebastian" "$APP" 2>/dev/null \
    && echo "Signed (ad-hoc)" || echo "codesign failed (unsigned)"
fi

echo "Built $APP"
