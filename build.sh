#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="${OUTPUT_DIR:-$HOME/Applications}/Codex 多账号助手.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.waiting.CodexCompanion</string>
<key>CFBundleName</key><string>Codex 多账号助手</string>
<key>CFBundleIconFile</key><string>Companion.icns</string>
<key>CFBundleExecutable</key><string>Companion</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.5.3</string>
<key>CFBundleVersion</key><string>20</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>

</dict></plist>
PLIST
mkdir -p "$app/Contents/Resources"
if [ ! -f Assets/Companion.icns ] || [ Assets/Companion.png -nt Assets/Companion.icns ]; then bash Assets/package-icon.sh; fi
cp Assets/Companion.icns "$app/Contents/Resources/Companion.icns"
sources=(main.swift Switch.swift History.swift Library.swift Panel.swift Quota.swift Display.swift Projects.swift SessionSync.swift Dashboard.swift Reading.swift FastWindow.swift)
if [ "${DISTRIBUTION:-0}" = 1 ]; then
  for arch in arm64 x86_64; do
    swiftc -O -D DISTRIBUTION -target "$arch-apple-macosx13.0" "${sources[@]}" -o "$OUTPUT_DIR/../$arch"
  done
  lipo -create "$OUTPUT_DIR/../arm64" "$OUTPUT_DIR/../x86_64" -output "$app/Contents/MacOS/Companion"
else
  swiftc -target "$(uname -m)-apple-macosx13.0" "${sources[@]}" Fixture.swift -o "$app/Contents/MacOS/Companion"
fi
codesign --force --sign - "$app"
codesign --verify --strict "$app"
