#!/bin/bash
# Wraps the app binary in build/Passpop.app, so it can sit in the Dock.
# Run it outside the Claude Code sandbox.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product PasspopApp
app=build/Passpop.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/PasspopApp" "$app/Contents/MacOS/Passpop"
swiftc scripts/make-icon.swift -o build/make-icon
build/make-icon "$app/Contents/Resources/AppIcon.icns"

version="$(sed -n 's/.*static let version = "\(.*\)"/\1/p' Sources/passpop/CLI.swift)"
[ -n "$version" ] || { echo "FAIL: no version found in Sources/passpop/CLI.swift"; exit 1; }

cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>Passpop</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>io.github.vertrillion.passpop</string>
  <key>CFBundleName</key><string>Passpop</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

codesign --force --sign - "$app"
echo "Built $app. Open it with: open $app"
