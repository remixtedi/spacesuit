#!/bin/bash
# Regenerates Resources/AppIcon.icns from the helmet in Sources/App/Helmet.swift.
# Run after changing the helmet; build.sh only copies the committed .icns.
set -euo pipefail
cd "$(dirname "$0")/.."

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

swiftc -parse-as-library -target "$(uname -m)-apple-macos26.0" \
    Sources/App/Helmet.swift Sources/App/Theme.swift scripts/make-icon.swift -o "$tmp/make-icon"
"$tmp/make-icon" "$tmp/icon.png"

set="$tmp/AppIcon.iconset"
mkdir "$set"
for s in 16 32 128 256 512; do
    sips -z $s $s "$tmp/icon.png" --out "$set/icon_${s}x${s}.png" >/dev/null
    sips -z $((s * 2)) $((s * 2)) "$tmp/icon.png" --out "$set/icon_${s}x${s}@2x.png" >/dev/null
done
mkdir -p Resources
iconutil -c icns "$set" -o Resources/AppIcon.icns
# build.sh --test checks this, so a changed helmet cannot ship with the old icon.
cat Sources/App/Helmet.swift Sources/App/Theme.swift scripts/make-icon.swift | shasum -a 256 | cut -d' ' -f1 > Resources/AppIcon.icns.source
echo "Wrote Resources/AppIcon.icns"
