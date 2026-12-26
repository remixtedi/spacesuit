#!/bin/bash
# Builds build/Spacesuit.app and signs it (see the end of this file).
#
#   scripts/build.sh              build the app
#   scripts/build.sh --install    build the app, copy it to /Applications (or $INSTALL_DIR)
#                                 and open it, quitting a running copy first
#   scripts/build.sh --release    build the app from a clean checkout, sign it with the release
#                                 certificate and zip it to build/Spacesuit.zip for install.sh
#   scripts/build.sh --test [name]  build and run the unit tests (only those whose name
#                                 contains `name`, if given), then the repo checks below and
#                                 a stdio check of the MCP helper (mcp/)
#   scripts/build.sh --snapshot   build build/Snapshot.app, which renders every pane to
#                                 PNGs in $SPACESUIT_SNAPSHOT_DIR and quits (dev only)
# Neither --test nor --snapshot rebuilds build/Spacesuit.app.
set -euo pipefail
cd "$(dirname "$0")/.."

# SkyLight (private) only at link time: on the compiler path it hides public modules such as QuickLook's.
# -num-threads: whole-module builds otherwise generate all their code on one core.
SWIFTC=(swiftc -O -num-threads 8 -swift-version 5 -Xlinker -F/System/Library/PrivateFrameworks -framework SkyLight -target "$(uname -m)-apple-macos26.0")
# The MCP helper (mcp/), which AI apps start. A SwiftPM package because it uses the MCP Swift SDK;
# the app itself stays one swiftc call with no dependencies. The first build fetches the SDK.
MCP_BUILD=(swift build --package-path mcp -c release --product spacesuit-mcp --triple "$(uname -m)-apple-macos26.0")
mkdir -p build
# Sets HELPER_BUILT to a helper built from this checkout's mcp/. A first build costs 2 CPU minutes and
# 2.5 GB of RAM, so finished helpers are shared by all checkouts, named by a hash of all that goes into one.
build_helper() {
    local cache="$HOME/Library/Caches/spacesuit-build" key
    key=$({ find -L mcp/Package.swift mcp/Package.resolved mcp/Sources -type f -print0 | sort -z | xargs -0 shasum -a 256
            swiftc --version 2>&1; xcodebuild -version; echo "${MCP_BUILD[*]}"; } | shasum -a 256 | cut -d' ' -f1)
    HELPER_BUILT="$cache/spacesuit-mcp-$key"
    if [ -x "$HELPER_BUILT" ]; then touch "$HELPER_BUILT"; return; fi
    "${MCP_BUILD[@]}" "$@"
    local built; built="$("${MCP_BUILD[@]}" --show-bin-path)/spacesuit-mcp"
    # Moved into place whole, so another checkout never sees half a file. No cache (a sandbox): use the build.
    if mkdir -p "$cache" && cp "$built" "$HELPER_BUILT.$$" && mv "$HELPER_BUILT.$$" "$HELPER_BUILT"; then
        find "$cache" -name 'spacesuit-mcp-*' -mtime +30 -delete
    else
        HELPER_BUILT="$built"
    fi
}
# compile swiftc ... -o <output>: runs the command, unless <output> is already there from the same command,
# sources, compiler and copy of this script. The key is written last, so a failed or interrupted compile is
# never reused.
compile() {
    local out="" key arg prev="" sources=()
    for arg in "$@"; do
        [ "$prev" != -o ] || out="$arg"
        [[ "$arg" != *.swift ]] || sources+=("$arg")
        prev="$arg"
    done
    key=$({ echo "$*"; shasum -a 256 "${sources[@]}" scripts/build.sh; swiftc --version 2>&1; xcodebuild -version; } | shasum -a 256)
    if [ -f "$out" ] && [ "$(cat "$out.key" 2>/dev/null)" = "$key" ]; then echo "$out is up to date"; return; fi
    rm -f "$out.key"
    "$@"
    echo "$key" > "$out.key"
}
SWIFTC=(compile "${SWIFTC[@]}")
# What Resources/AppIcon.icns is drawn from.
icon_source_hash() { cat Sources/App/Helmet.swift Sources/App/Theme.swift scripts/make-icon.swift | shasum -a 256 | cut -d' ' -f1; }

if [ "${1:-}" = "--test" ]; then
    # Unoptimized: the tests spend their time waiting, not computing, and this compiles about 7x faster.
    SWIFTC+=(-Onone -wmo)
    # The UI-free tool logic plus the tests (tests/main.swift is their entry point).
    # -D TESTS: real home paths point into a temp folder, and calls that change the real
    # system (wallpaper agent, Ctrl+arrow shortcuts, usage signal) crash the test run.
    "${SWIFTC[@]}" -D TESTS Sources/Tools/*/*.swift tests/*.swift -o build/spacesuit-tests
    # Twelve processes at once, since the tests mostly wait. Each has its own name, so its own settings domain.
    pids=()
    for i in {0..11}; do
        ln -f build/spacesuit-tests "build/spacesuit-tests-$i"
        SPACESUIT_TEST_SHARD=$i/12 "build/spacesuit-tests-$i" "${@:2}" > "build/tests-$i.log" 2>&1 &
        pids+=($!)
    done
    passed=true
    for i in {0..11}; do
        wait "${pids[$i]}" || { echo "FAIL test process $i (exit $?)" >> "build/tests-$i.log"; passed=false; }
        cat "build/tests-$i.log"
    done
    $passed || exit 1
    echo "all tests passed"
    fail() { echo "FAIL $*"; exit 1; }
    # Every test function is listed in tests/main.swift; an unlisted one never runs.
    unlisted=$(comm -23 <(grep -ohE '^(@MainActor )?func test_[A-Za-z0-9_]+' tests/*.swift | sed -E 's/^(@MainActor )?func //' | sort -u) \
                        <(grep -oE '\("test_[A-Za-z0-9_]+"' tests/main.swift | tr -d '("' | sort -u))
    [ -z "$unlisted" ] || fail "tests missing from the tests array in tests/main.swift:" $unlisted
    # Sources/Tools is compiled into the tests without Sources/App, so it stays UI-free.
    ! grep -ln '^import SwiftUI' Sources/Tools/*/*.swift || fail "Sources/Tools must not import SwiftUI"
    # Each tool keeps its settings under its own prefix (jetpack.*, visor.*, comms.*, usage.*).
    for dir in Sources/Tools/*/; do
        tool=$(basename "$dir" | tr '[:upper:]' '[:lower:]')
        keys=$(grep -hE 'efaults|save\(|bool\(|Key = ' "$dir"*.swift | grep -oE '(forKey: |Key = |save\([a-zA-Z]+, |bool\()"[^"]+"' | grep -oE '"[^"]+"' || true)
        keys+=$'\n'$(sed -n '/enum Keys/,/^    }/p' "$dir"*.swift | grep -oE '"[^"]+"' || true)
        keys=$(grep . <<< "$keys" || true)
        bad=$(grep -v "^\"$tool\." <<< "$keys" || true)
        [ -z "$bad" ] || fail "settings keys in $dir must start with $tool.:" $bad
    done
    # The committed icon was made from the current helmet (scripts/make-icon.sh records this).
    [ "$(icon_source_hash)" = "$(cat Resources/AppIcon.icns.source)" ] ||
        fail "Sources/App/Helmet.swift, Theme.swift or scripts/make-icon.swift changed: run scripts/make-icon.sh and commit Resources/"
    # Every search entry must point at a setting on the page it opens
    # (a SettingsRow title or a searchTarget id in that page's *Pane.swift).
    entries=$(grep -o 'SearchItem(title: "[^"]*", location: "[^"][^"]*", pane: \.[a-z]*' Sources/App/SettingsView.swift |
        sed -E 's/SearchItem\(title: "([^"]*)".*pane: \.([a-z]*)/\2 \1/' || true)
    [ -n "$entries" ] || fail "found no search entries in Sources/App/SettingsView.swift"
    while read -r pane title; do
        file=$(ls Sources/App/*Pane.swift | grep -i "/${pane}Pane.swift" || true)
        [ -n "$file" ] && grep -qF -e "SettingsRow(title: \"$title\"" -e "searchTarget(\"$title\")" "$file" ||
            fail "search entry \"$title\" has no setting on the $pane page"
    done <<< "$entries"
    echo "search entries all point at settings on their page ($(wc -l <<< "$entries" | tr -d ' '))"
    # The helper over stdio, as an AI app starts it, pointed at a socket nobody listens on.
    build_helper -q
    compile swiftc -parse-as-library scripts/mcp-check.swift Sources/Tools/MCP/MCPWire.swift -o build/mcp-check
    # A short path: macOS caps socket paths at 104 bytes, and a deep checkout would exceed it.
    sock_dir=$(mktemp -d /tmp/spacesuit-mcp.XXXXXX)
    SPACESUIT_MCP_SOCKET="$sock_dir/no-app.sock" build/mcp-check "$HELPER_BUILT"
    rmdir "$sock_dir"
    exit 0
fi

APP=build/Spacesuit.app
BUNDLE_ID=com.remixtedi.spacesuit
VERSION=$(cat VERSION)
# Commits so far, so it goes up with every merge. 1 for a source download without git history.
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
if [ "${1:-}" = "--release" ]; then
    [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "FAIL VERSION must look like 1.2.3, not \"$VERSION\""; exit 1; }
    # Asks GitHub, since local tags may be stale. Offline, git's error stops the build here.
    PUBLISHED=$(git ls-remote --tags origin "v$VERSION")
    [ -z "$PUBLISHED" ] || { echo "FAIL $VERSION is already published: raise it in VERSION"; exit 1; }
    [ -z "$(git status --porcelain)" ] || { echo "FAIL commit or stash your changes first: a release must match its tag"; exit 1; }
    # This version's part of the release notes, for its GitHub page.
    mkdir -p build
    awk -v version="$VERSION" '/^## /{ mine = $2 == version; next } mine' CHANGELOG.md > build/release-notes.md
    grep -q '^- ' build/release-notes.md || { echo "FAIL CHANGELOG.md has no changes under \"## $VERSION\""; exit 1; }
    printf '%s\n' '**Install or update:** paste this into Terminal. A zip downloaded with a browser is blocked by macOS.' '' '```sh' \
        'curl -fsSL https://raw.githubusercontent.com/remixtedi/spacesuit/main/install.sh | bash' '```' >> build/release-notes.md
    # The certificate install.sh accepts, by its hash. codesign fails if the keychain doesn't have it.
    SIGN_IDENTITY=$(sed -n 's/^CERT=//p' install.sh)
fi
if [ "${1:-}" = "--snapshot" ]; then
    # Own identity: no shared settings or Accessibility grant with the real app.
    APP=build/Snapshot.app
    BUNDLE_ID=com.remixtedi.spacesuit.snapshot
    SWIFTC+=(-D SNAPSHOT -Onone) # unoptimized: only draws PNGs, and compiles in under half the time
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# Apache-2.0 requires shipping the licence and the packages' NOTICE texts with the helper binary.
cp -R NOTICE LICENSE LICENSES "$APP/Contents/Resources/"
cp CHANGELOG.md "$APP/Contents/Resources/" # the release notes the app shows
# Its presence is what lets the app update itself (Sources/Tools/Update), so only a release carries it.
[ "${1:-}" != "--release" ] || cp install.sh "$APP/Contents/Resources/"
# Whole-module, so the compiler writes one const-values file for the App Intents metadata below.
INTENTS=build/intents
rm -rf "$INTENTS" && mkdir -p "$INTENTS"
echo '["AppIntent","EntityQuery","AppEntity","TransientEntity","AppEnum","AppShortcutsProvider","AppIntentsPackage"]' > "$INTENTS/protocols.json"
# Compiled outside the bundle, which is rebuilt and signed every time. The app and the snapshot app each keep their own.
COMPILED="build/compiled/$(basename "$APP" .app)"
mkdir -p "$COMPILED"
"${SWIFTC[@]}" -parse-as-library -wmo -module-name Spacesuit Sources/*/*.swift Sources/Tools/*/*.swift -o "$COMPILED/Spacesuit" \
    -Xfrontend -const-gather-protocols-file -Xfrontend "$INTENTS/protocols.json" -emit-const-values-path "$COMPILED/Spacesuit.swiftconstvalues"
cp "$COMPILED/Spacesuit" "$APP/Contents/MacOS/Spacesuit"
# Shortcuts only lists the app's actions (Sources/App/CommsIntents.swift) if Contents/Resources has
# Metadata.appintents. Xcode makes it with this tool; it runs the same way outside Xcode.
ls "$PWD"/Sources/*/*.swift "$PWD"/Sources/Tools/*/*.swift > "$INTENTS/sources.txt"
echo "$PWD/$COMPILED/Spacesuit.swiftconstvalues" > "$INTENTS/constvalues.txt"
"$(xcrun --find appintentsmetadataprocessor)" --output "$APP/Contents/Resources" \
    --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" --module-name Spacesuit \
    --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" --xcode-version "$(xcodebuild -version | awk '/Build version/ {print $3}')" \
    --platform-family macOS --deployment-target 26.0 --target-triple "$(uname -m)-apple-macos26.0" \
    --binary-file "$APP/Contents/MacOS/Spacesuit" --source-file-list "$INTENTS/sources.txt" \
    --swift-const-vals-list "$INTENTS/constvalues.txt" --force > "$INTENTS/processor.log" 2>&1 ||
    { cat "$INTENTS/processor.log"; echo "FAIL appintentsmetadataprocessor"; exit 1; }
if [ "${1:-}" != "--snapshot" ]; then
    build_helper
    cp "$HELPER_BUILT" "$APP/Contents/MacOS/spacesuit-mcp"
    strip -x "$APP/Contents/MacOS/spacesuit-mcp" # local symbols only; halves its size
fi
for intent in EngageHighStereoIntent ReleaseHighStereoIntent CommsStatusIntent; do
    grep -q "\"$intent\"" "$APP/Contents/Resources/Metadata.appintents/extract.actionsdata" ||
        { echo "FAIL Shortcuts action $intent is missing from Metadata.appintents"; exit 1; }
done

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
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSUIElement</key><true/>
    <key>NSMicrophoneUsageDescription</key><string>Comms keeps the AirPods mic ready so dictation starts at once. Nothing is recorded.</string>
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
# The hardened runtime blocks the microphone unless this entitlement is signed in (Comms' Instant Mic).
ENTITLEMENTS=build/Spacesuit.entitlements
cat > "$ENTITLEMENTS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.device.audio-input</key><true/>
</dict>
</plist>
PLIST
HELPER="$APP/Contents/MacOS/spacesuit-mcp"
# Nested code is signed first, with the same identity and hardened runtime; it needs no entitlements.
if [ -f "$HELPER" ]; then
    codesign --force --options runtime ${TIMESTAMP} --identifier "$BUNDLE_ID.mcp" --sign "${IDENTITY:--}" "$HELPER"
    [[ "$(codesign -dv "$HELPER" 2>&1)" == *"flags="*"runtime)"* ]] || { echo "FAIL $HELPER is not signed with the hardened runtime"; exit 1; }
fi
codesign --force --options runtime --entitlements "$ENTITLEMENTS" ${TIMESTAMP} --sign "${IDENTITY:--}" "$APP"
codesign --verify --strict "$APP" || { echo "FAIL $APP does not verify"; exit 1; }
[[ "$(codesign -dv "$APP" 2>&1)" == *"flags="*"runtime)"* ]] || { echo "FAIL $APP is not signed with the hardened runtime"; exit 1; }
codesign -d --entitlements - "$APP" 2>/dev/null | grep -q device.audio-input || { echo "FAIL $APP is missing the audio-input entitlement"; exit 1; }
echo "Built $APP (signed: ${IDENTITY:-ad-hoc})"
[ -n "$IDENTITY" ] || echo "Ad-hoc signed: macOS drops the Accessibility grant on every rebuild. Reset it with: tccutil reset Accessibility $BUNDLE_ID"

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

if [ "${1:-}" = "--release" ]; then
    rm -f build/Spacesuit.zip
    ditto -c -k --keepParent "$APP" build/Spacesuit.zip
    echo "Zipped build/Spacesuit.zip. Try it, then publish it:"
    echo "  SPACESUIT_ZIP_URL=file://$PWD/build/Spacesuit.zip ./install.sh"
    echo "  gh release create v$VERSION build/Spacesuit.zip --target $(git rev-parse HEAD) --title \"Spacesuit $VERSION\" --notes-file build/release-notes.md"
fi
