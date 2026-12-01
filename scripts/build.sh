#!/bin/bash
# Builds build/Spacesuit.app and signs it (see the end of this file).
#
#   scripts/build.sh              build the app
#   scripts/build.sh --install    build the app, copy it to /Applications (or $INSTALL_DIR)
#                                 and open it, quitting a running copy first
#   scripts/build.sh --test       build and run the unit tests
#   scripts/build.sh --snapshot   build build/Snapshot.app, which renders every pane to
#                                 PNGs in $SPACESUIT_SNAPSHOT_DIR and quits (dev only)
set -euo pipefail
cd "$(dirname "$0")/.."

# SkyLight (private) only at link time: on the compiler path it hides public modules such as QuickLook's.
SWIFTC=(swiftc -O -swift-version 5 -Xlinker -F/System/Library/PrivateFrameworks -framework SkyLight -target "$(uname -m)-apple-macos26.0")
mkdir -p build

if [ "${1:-}" = "--test" ]; then
    # The UI-free tool logic plus the tests (tests/main.swift is their entry point).
    "${SWIFTC[@]}" Sources/Tools/*/*.swift tests/*.swift -o build/spacesuit-tests
    build/spacesuit-tests
    # Every search entry must point at a setting on the page it opens
    # (a SettingsRow title or a searchTarget id in that page's *Pane.swift).
    entries=$(grep -o 'SearchItem(title: "[^"]*", location: "[^"][^"]*", pane: \.[a-z]*' Sources/App/SettingsView.swift |
        sed -E 's/SearchItem\(title: "([^"]*)".*pane: \.([a-z]*)/\2 \1/' || true)
    [ -n "$entries" ] || { echo "FAIL found no search entries in Sources/App/SettingsView.swift"; exit 1; }
    while read -r pane title; do
        file=$(ls Sources/App/*Pane.swift | grep -i "/${pane}Pane.swift" || true)
        [ -n "$file" ] && grep -qF -e "SettingsRow(title: \"$title\"" -e "searchTarget(\"$title\")" "$file" ||
            { echo "FAIL search entry \"$title\" has no setting on the $pane page"; exit 1; }
    done <<< "$entries"
    echo "search entries all point at settings on their page ($(wc -l <<< "$entries" | tr -d ' '))"
    exit 0
fi

APP=build/Spacesuit.app
BUNDLE_ID=com.remixtedi.spacesuit
if [ "${1:-}" = "--snapshot" ]; then
    # Own identity: no shared settings or Accessibility grant with the real app.
    APP=build/Snapshot.app
    BUNDLE_ID=com.remixtedi.spacesuit.snapshot
    SWIFTC+=(-D SNAPSHOT)
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
"${SWIFTC[@]}" -parse-as-library Sources/*/*.swift Sources/Tools/*/*.swift -o "$APP/Contents/MacOS/Spacesuit"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleName</key><string>Spacesuit</string>
    <key>CFBundleExecutable</key><string>Spacesuit</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# An ad-hoc signature ties the Accessibility grant to this exact build, so every
# rebuild silently loses it. A real certificate (Apple Development is enough) keeps
# the grant across rebuilds. Override with SIGN_IDENTITY=- to force ad-hoc.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')}"
# Hardened runtime: without it, DYLD_INSERT_LIBRARIES could load code into Spacesuit
# and use its Accessibility grant.
# Notarization (needed to run on other Macs) requires a secure timestamp.
TIMESTAMP=$([[ "$IDENTITY" == "Developer ID"* ]] && echo --timestamp || true)
codesign --force --options runtime ${TIMESTAMP} --sign "${IDENTITY:--}" "$APP"
[[ "$(codesign -dv "$APP" 2>&1)" == *"flags="*"runtime)"* ]] || { echo "FAIL $APP is not signed with the hardened runtime"; exit 1; }
echo "Built $APP (signed: ${IDENTITY:-ad-hoc})"

if [ "${1:-}" = "--install" ]; then
    DEST="${INSTALL_DIR:-/Applications}/Spacesuit.app"
    # A plain TERM is a normal quit for Spacesuit: it gives Ctrl+arrow back to macOS first.
    # Any running copy goes, the one in build/ too: two copies would fight over the hotkeys.
    if pgrep -x Spacesuit >/dev/null; then
        pkill -x Spacesuit || true
        for _ in $(seq 50); do pgrep -x Spacesuit >/dev/null || break; sleep 0.1; done
        ! pgrep -x Spacesuit >/dev/null || { echo "FAIL Spacesuit is still running; quit it and try again"; exit 1; }
    fi
    rm -rf "$DEST"
    ditto "$APP" "$DEST"   # keeps the signature intact
    codesign --verify --strict "$DEST" || { echo "FAIL $DEST did not keep its signature"; exit 1; }
    open "$DEST"
    echo "Installed and opened $DEST"
fi
