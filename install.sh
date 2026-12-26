#!/bin/bash
# Installs Spacesuit, or updates it, from the latest GitHub release:
#
#   curl -fsSL https://raw.githubusercontent.com/remixtedi/spacesuit/main/install.sh | bash
#
# Spacesuit isn't notarized by Apple, so macOS blocks a copy downloaded with a browser. curl doesn't
# mark its downloads as quarantined, so this copy opens normally.
set -euo pipefail

# SHA-1 of the certificate every release is signed with. scripts/build.sh --release signs with this one.
# Changing it stops every installed copy from updating itself: each one accepts only the certificate in its own copy
# of this script. Everyone would have to run the command above again, then allow Accessibility and the microphone again.
CERT=83654EE836A33E72D2043490D8C42F72A3E89C54
# SPACESUIT_ZIP_URL tries a build before it is released (file:// works too).
URL="${SPACESUIT_ZIP_URL:-https://github.com/remixtedi/spacesuit/releases/latest/download/Spacesuit.zip}"

fail() { echo "Spacesuit was not installed: $*" >&2; exit 1; }

# -a: when Spacesuit runs this script to update itself, pgrep and pkill would otherwise skip it.
running() { pgrep -a -U "$UID" -x Spacesuit >/dev/null; }

# A function called on the last line, so a download cut off halfway runs nothing.
main() {
    [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || fail "it needs macOS 26 or newer."
    [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] || fail "it needs a Mac with Apple silicon."
    local dir="${INSTALL_DIR:-/Applications}"
    mkdir -p "$dir"
    [ -w "$dir" ] || fail "you can't write to $dir. Put INSTALL_DIR=~/Applications before bash to install it there."

    # Next to the installed app, so putting it in place is only a rename.
    app="$dir/Spacesuit.app" new="$dir/.Spacesuit-new.app" old="$dir/.Spacesuit-old.app"
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp" "$new"' EXIT
    echo "Downloading Spacesuit"
    # Gives up when the download stalls for 30 seconds: curl would wait forever, and the app would stay on "Updating…".
    curl -fsSL --connect-timeout 15 --speed-limit 1000 --speed-time 30 "$URL" -o "$tmp/Spacesuit.zip" || fail "the download failed."
    ditto -x -k "$tmp/Spacesuit.zip" "$tmp"
    codesign --verify --strict -R="identifier \"com.remixtedi.spacesuit\" and certificate leaf = H\"$CERT\"" \
        "$tmp/Spacesuit.app" || fail "the download isn't signed with Spacesuit's release certificate."

    rm -rf "$new"
    ditto "$tmp/Spacesuit.app" "$new" || fail "it couldn't be copied to $dir."

    # A plain TERM is a normal quit for Spacesuit: it gives Ctrl+arrow back to macOS first.
    if running; then
        pkill -a -U "$UID" -x Spacesuit || true
        for _ in $(seq 50); do running || break; sleep 0.1; done
        ! running || fail "Spacesuit is still running. Quit it and try again."
    fi
    rm -rf "$old"
    # The old copy stays until the new one is in place, and comes back if that fails.
    if [ -e "$app" ] && ! mv "$app" "$old"; then open "$app"; fail "macOS didn't allow replacing $app."; fi
    if ! mv "$new" "$app"; then
        [ ! -e "$old" ] || { mv "$old" "$app"; open "$app"; }
        fail "it couldn't be put in $dir."
    fi
    rm -rf "$old"
    open "$app"
    echo "Installed and opened $app. Look for the helmet in the menu bar."
}
main
