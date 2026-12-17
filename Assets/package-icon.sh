#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p Companion.iconset
for size in 16 32 128 256 512; do
  for scale in 1 2; do
    suffix=""
    if [ "$scale" = 2 ]; then suffix="@2x"; fi
    sips -Z "$((size * scale))" Companion.png --out "Companion.iconset/icon_${size}x${size}${suffix}.png" >/dev/null
  done
done
iconutil -c icns Companion.iconset -o Companion.icns
