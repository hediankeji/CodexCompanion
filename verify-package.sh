#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/dist"
shasum -a 256 -c SHA256SUMS.txt
work=$(mktemp -d)
mkdir "$work/image"
name=CodexCompanion-2.4.0-Universal
hdiutil attach -nobrowse -readonly -mountpoint "$work/image" "$name.dmg"
trap 'hdiutil detach "$work/image" >/dev/null' EXIT
pkgutil --expand-full "$name.pkg" "$work/pkg"
pkgutil --payload-files "$name.pkg"
grep -o 'install-location="[^"]*"' "$work/pkg/PackageInfo"
ls -l "$work/image"
app="$work/image/Codex 多账号助手.app"
bin="$app/Contents/MacOS/Companion"
test -L "$work/image/Applications"
codesign --verify --strict --all-architectures "$app"
codesign --verify --strict --all-architectures "$work/pkg/Payload/Codex 多账号助手.app"
diff -r "$app" "$work/pkg/Payload/Codex 多账号助手.app"
file "$bin"
otool -arch all -l "$bin" | grep minos
if LC_ALL=C grep -aqF "$HOME/" "$bin"; then echo 'found build path';exit 1;fi
echo 'Package contents verified'
