#!/bin/bash
# Builds build/Notch Prompter.app. Usage: ./build.sh [--run] [path/to/script.md]
set -euo pipefail
cd "$(dirname "$0")"
VERSION="1.0.0"
APP="build/Notch Prompter.app"
rm -rf build; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 app/NotchPrompter.swift -o "$APP/Contents/MacOS/NotchPrompter"

# app icon from tools/icon_1024.png (regenerate with: swift tools/make_icon.swift tools/icon_1024.png)
ICONSET=build/AppIcon.iconset; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s tools/icon_1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) tools/icon_1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"; rm -rf "$ICONSET"
cp examples/sample-script.md "$APP/Contents/Resources/sample-script.md"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.notch-prompter</string>
  <key>CFBundleName</key><string>Notch Prompter</string>
  <key>CFBundleDisplayName</key><string>Notch Prompter</string>
  <key>CFBundleExecutable</key><string>NotchPrompter</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.video</string>
  <key>NSHumanReadableCopyright</key><string>© 2026 Kshitiz Mittal</string>
  <key>NSMicrophoneUsageDescription</key><string>Notch Prompter listens to you so the script scrolls as you speak. Audio stays on this Mac.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Speech is recognised on-device to follow your place in the script.</string>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
echo "Built $APP"
if [[ "${1:-}" == "--run" ]]; then
  pkill -x NotchPrompter 2>/dev/null || true; sleep 0.5
  if [[ -n "${2:-}" ]]; then open "$APP" --args "$2"; else open "$APP"; fi
fi
