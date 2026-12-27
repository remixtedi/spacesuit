---
name: verify
description: Use when a Spacesuit change needs checking before a commit, a pull request or saying it works, and when asked to test, run, screenshot or look at the app.
---

# Verify a Spacesuit change

Do every step whose "when" matches the change. Report what you ran, what it printed, and what is still unchecked.

## 1. Tests: always

```sh
scripts/build.sh --test          # everything, plus the repo checks
scripts/build.sh --test visor    # only tests with "visor" in the name, while you iterate
```

It must print `all tests passed` and end with exit code 0. The tests don't compile `Sources/App`: step 2 or
`scripts/build.sh` does.

## 2. Pictures: when anything in `Sources/App` changed

```sh
scripts/build.sh --snapshot
dir=$(mktemp -d)
SPACESUIT_SNAPSHOT_DIR="$dir" build/Snapshot.app/Contents/MacOS/Spacesuit; echo "exit $?"; ls "$dir"
```

It opens a window for about 30 seconds and exits 0. It has its own settings and never touches the keys, the wallpaper
or the AirPods, so it is safe while the user works. Then **open the PNGs of the pages you changed, light and dark**,
and look for cut-off text, wrong colors and broken alignment.

- Your new state isn't in any picture: add a step for it in `Sources/App/Snapshot.swift`.
- After an animation a picture can still show how things were before it. Check the state in code instead.

## 3. MCP helper: when `mcp/` or `Sources/Tools/MCP` changed

Step 1 checks the tool list. To call read-only tools on the Spacesuit that is running now:

```sh
scripts/build.sh
build/mcp-check build/Spacesuit.app/Contents/MacOS/spacesuit-mcp visor_status comms_status
```

The running app answers, so this tests your change to the app's side only if the running app is your build (step 4).

## 4. The real app: when pictures can't show it

That is hotkeys, swipes, the wallpaper, AirPods audio, what MCP tools do, permissions, updates, launching and quitting.

**Ask the user first.** `scripts/build.sh --install` replaces the Spacesuit they use every day. A build signed with
another certificate than the installed copy also loses its Accessibility and microphone permission, and a local build
doesn't update itself. If they say no, give them the steps to try and report this part as unchecked.

```sh
ps -o comm= -p "$(pgrep -x Spacesuit)"   # which copy is running
scripts/build.sh --install
```

Then use the change: through Spacesuit's MCP tools if they cover it, and put back every setting you changed.

**Quitting**, when you touched a window, a sheet, launch or quit: open that window or sheet, run `pkill -x Spacesuit`,
and check with `pgrep -x Spacesuit` that it is gone within 5 seconds. `install.sh` waits no longer than that, so an app
that stays open can't update itself.

To give the user the released version back, run the install command from the README.

## 5. Only the user can check

- how a trackpad swipe or a desktop switch feels
- how the AirPods sound, and whether dictation starts at once
- macOS's permission prompts

Give exact steps and what they should see. Never report these as working because the tests pass.
