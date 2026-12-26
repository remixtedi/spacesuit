#!/bin/bash
# Installs Spacesuit, or updates it, from the latest GitHub release:
#
#   curl -fsSL https://raw.githubusercontent.com/remixtedi/spacesuit/main/install.sh | bash
#
# Spacesuit isn't notarized by Apple, so macOS blocks a copy downloaded with a browser. curl doesn't
# mark its downloads as quarantined, so this copy opens normally.
set -euo pipefail

# SHA-1 of the certificate every release is signed with. scripts/build.sh --release signs with this one.
# Changing it makes everyone allow Accessibility and the microphone again after the update.
CERT=83654EE836A33E72D2043490D8C42F72A3E89C54
# SPACESUIT_ZIP_URL tries a build before it is released (file:// works too).
URL="${SPACESUIT_ZIP_URL:-https://github.com/remixtedi/spacesuit/releases/latest/download/Spacesuit.zip}"

fail() { echo "Spacesuit was not installed: $*" >&2; exit 1; }

# A function called on the last line, so a download cut off halfway runs nothing.
main() {
    [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || fail "it needs macOS 26 or newer."
    [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] || fail "it needs a Mac with Apple silicon."
    local dir="${INSTALL_DIR:-/Applications}"
    mkdir -p "$dir"
    [ -w "$dir" ] || fail "you can't write to $dir. Put INSTALL_DIR=~/Applications before bash to install it there."

    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    echo "Downloading Spacesuit"
    curl -fsSL "$URL" -o "$tmp/Spacesuit.zip" || fail "the download failed."
    ditto -x -k "$tmp/Spacesuit.zip" "$tmp"
    codesign --verify --strict -R="identifier \"com.remixtedi.spacesuit\" and certificate leaf = H\"$CERT\"" \
        "$tmp/Spacesuit.app" || fail "the download isn't signed with Spacesuit's release certificate."

    # A plain TERM is a normal quit for Spacesuit: it gives Ctrl+arrow back to macOS first.
    if pgrep -x Spacesuit >/dev/null; then
        pkill -x Spacesuit || true
        for _ in $(seq 50); do pgrep -x Spacesuit >/dev/null || break; sleep 0.1; done
        ! pgrep -x Spacesuit >/dev/null || fail "Spacesuit is still running. Quit it and try again."
    fi
    rm -rf "$dir/Spacesuit.app"
    ditto "$tmp/Spacesuit.app" "$dir/Spacesuit.app"
    open "$dir/Spacesuit.app"
    echo "Installed and opened $dir/Spacesuit.app. Look for the helmet in the menu bar."
}
main
