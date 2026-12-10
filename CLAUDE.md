# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Spacesuit is a macOS 26+ menu bar app (SwiftUI, `LSUIElement`) that hosts small tools: **Jetpack**
(instant desktop switching) and **Visor** (one rotating wallpaper on every Space and display).

## Commands

There is no Xcode project and no SwiftPM package. Everything goes through `swiftc` in `scripts/build.sh`.

```sh
scripts/build.sh              # build and sign build/Spacesuit.app
scripts/build.sh --install    # same, then quit the running copy, copy to /Applications and open it
scripts/build.sh --test       # build build/spacesuit-tests, run it, then check search entries
scripts/build.sh --snapshot   # build build/Snapshot.app: renders every pane to PNGs and quits
SPACESUIT_SNAPSHOT_DIR=/some/dir open build/Snapshot.app   # where the PNGs go (default /tmp)
scripts/make-icon.sh          # regenerate Resources/AppIcon.icns from Sources/App/Helmet.swift
```

- `--test` and `--snapshot` do **not** rebuild `build/Spacesuit.app`. After a UI change, run plain
  `scripts/build.sh`, quit the running app, and relaunch it before checking the real menu bar app.
- There is no per-test filter. The whole suite runs in a few seconds. To run one test, temporarily trim
  the `tests` array in `tests/main.swift`.
- New tests are plain functions using `check(_:_:)`, and must be added to the `tests` array in
  `tests/main.swift` or they never run.
- `build.sh` never regenerates the icon: it only copies `Resources/AppIcon.icns`. Rerun
  `make-icon.sh` and commit the result after changing the helmet.

## Architecture

- **Two compile units.** The app is `Sources/App/*.swift` + `Sources/Tools/*/*.swift`
  (`-parse-as-library`). The test binary is `Sources/Tools/*/*.swift` + `tests/*.swift`, with
  `tests/main.swift` as the entry point. Code in `Sources/Tools/` must therefore never depend on
  SwiftUI views or anything in `Sources/App/`.
- **State.** `AppDelegate` owns one `AppState` (`Sources/App/SpacesuitApp.swift`), which owns the
  `@Observable` `Jetpack` and `Visor` instances and is passed to views through `.environment`. Scenes:
  a `MenuBarExtra` (`MenuContent`) and a single settings `Window` (`SettingsView` with one `*Pane.swift`
  per sidebar entry). Closing the window must not quit the app.
- **Settings persistence.** Each tool's properties write `UserDefaults` in their `didSet`, under
  `jetpack.*` / `visor.*` keys, and re-apply immediately (no restart).
- **Jetpack** (`Sources/Tools/Jetpack/`), ported from noswoosh (see `NOTICE`):
  - `Spaces.swift` reads Spaces through private SkyLight calls declared with `@_silgen_name`.
  - `Swipe.swift` posts a synthetic Dock swipe through undocumented `CGEvent` fields. The payload layout
    differs on macOS 27. `switchSpeed` (set from `Jetpack.speed`) picks the terminal velocity: 40/60/80
    slide, nil keeps the instant recipe. `switchTo(space:)` jumps several desktops on the cursor's display.
  - `Follow.swift` (app follow, technique from Space Rabbit): pure `followTarget` and `FollowGate`
    decide; `Jetpack.appActivated` reads windows and calls `switchTo(space:)`. Every desktop change
    follow did not cause stamps `lastUserSwitch`, so follow never chases macOS's own activation.
    An activation that arrives before `activeSpaceDidChange` (`settledSpace` differs) is macOS's own
    landing activation and is never followed.
  - The empty-desktop yank guard checks on-screen windows only (hidden, minimized and closed windows
    still report their old desktop) and puts an invisible key `AnchorPanel` there before activating
    Spacesuit, so an open Settings window on another desktop cannot pull the user back.
  - `Jetpack.swift` wires Carbon hotkeys (⌃←/⌃→) and a swipe event tap to `switchSpace`. It also polls
    Accessibility trust. macOS reads trust at process start, so a new grant needs a relaunch
    (`AppState.relaunch()`).
  - `SystemShortcuts.swift` toggles macOS's own animated ⌃-arrow shortcuts through live state only,
    never the saved prefs. Jetpack restores them only if it was the one that turned them off.
- **Visor** (`Sources/Tools/Visor/`): `WallpaperStore` rewrites the undocumented
  `~/Library/Application Support/com.apple.wallpaper/Store/Index.plist` (one image under
  `AllSpacesAndDisplays`), backs it up once to `~/Library/Application Support/Spacesuit/`, then
  restarts `WallpaperAgent`. Visor is off until the user turns it on. Tests use an empty folder so the
  real wallpaper is never touched. Keep it that way.
  `WallpaperStore.images(in:)` keeps only regular files whose header bytes are JPEG, PNG or HEIC; it never
  decodes them in-process. "Only use approved pictures" (`visor.approvedOnly`) filters rotation through
  `Approvals` (SHA-256 hashes in `Approved pictures.json`), which is used only on `Visor.work`. Tests pass
  `Visor(approvals:)` a temp file so the user's list is never touched.
- **Usage** (`Sources/Tools/Usage/`): at most one anonymous TelemetryDeck signal a day (random ID only),
  on by default, switched off in General › Privacy. Tests must never call `Usage.sendIfDue`.
- **Settings search.** `SearchItem` entries in `SettingsView.swift` must use a title that matches a
  `SettingsRow(title:)` or `.searchTarget("…")` on the target pane. `build.sh --test` greps for this
  and fails on a mismatch. Clicking a result calls `AppState.reveal(_:in:)`, which switches pane and
  sets `highlight`.
- **Snapshot build.** `-D SNAPSHOT` compiles `Sources/App/Snapshot.swift`, uses its own bundle id, and
  skips starting the tools, so it never takes keys or changes the wallpaper. Use it to check UI
  changes visually.

## Build and signing gotchas

- SkyLight is passed only to the linker (`-Xlinker -F/System/Library/PrivateFrameworks`). Putting it
  on the compiler search path hides public modules such as QuickLook.
- `build.sh` signs with the first Apple Development or Developer ID identity in the keychain, with the
  hardened runtime (the script fails if it is missing). `SIGN_IDENTITY=-` forces ad-hoc. Ad-hoc builds
  lose the Accessibility grant on every rebuild: `tccutil reset Accessibility com.remixtedi.spacesuit`.
- The app version lives in the `Info.plist` heredoc inside `build.sh`.
