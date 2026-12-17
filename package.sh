#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'python3 -c "import shutil,sys;shutil.rmtree(sys.argv[1])" "$work"' EXIT
mkdir -p dist "$work/image"
OUTPUT_DIR="$work/image" DISTRIBUTION=1 bash build.sh
app="$work/image/Codex 多账号助手.app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
name="CodexCompanion-$version-Universal"
archs=$(lipo -archs "$app/Contents/MacOS/Companion")
[[ "$archs" == *arm64* && "$archs" == *x86_64* ]]
xattr -cr "$app"
codesign --verify --all-architectures --strict "$app"
pkgbuild --analyze --root "$work/image" "$work/components.plist"
plutil -replace 0.BundleIsRelocatable -bool false "$work/components.plist"
pkgbuild --root "$work/image" --component-plist "$work/components.plist" --identifier local.waiting.CodexCompanion.installer --version "$version" --install-location /Applications "$work/$name.pkg"
cp 安装说明.txt "$work/image/"
ln -s /Applications "$work/image/Applications"
hdiutil create -quiet -volname "Codex 多账号助手 $version" -srcfolder "$work/image" -format UDZO -fs HFS+ "$work/$name.dmg"
hdiutil verify -quiet "$work/$name.dmg"
cp "$work/$name.pkg" "$work/$name.dmg" dist/
cd dist
shasum -a 256 "$name.dmg" "$name.pkg" > SHA256SUMS.txt
cat SHA256SUMS.txt
