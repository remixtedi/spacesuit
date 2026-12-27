# Contributing to Spacesuit

Thanks for helping. Bug reports, fixes, new tools and design ideas are all welcome.

## Before you start

- **Bugs:** open an [issue](https://github.com/remixtedi/spacesuit/issues/new/choose). Include your macOS
  version, which tool it affects, and steps to reproduce.
- **New features or tools:** open an issue first so we can agree on the idea before you spend time on it.
  Spacesuit aims to stay small: each tool does one thing and can be turned off.
- **Security problems:** do not open a public issue. See [SECURITY.md](SECURITY.md).

## Set up

You need macOS 26 or newer and the Xcode Command Line Tools (`xcode-select --install`). No Xcode project:
everything builds through one script. The app is one `swiftc` call with no dependencies. The MCP helper in
`mcp/` is a small SwiftPM package that uses the MCP Swift SDK; the script builds it too, and its first
build downloads the SDK.

```sh
git clone https://github.com/remixtedi/spacesuit.git
cd spacesuit
scripts/build.sh --test   # run the tests
scripts/build.sh          # build build/Spacesuit.app
open build/Spacesuit.app
```

Jetpack needs Accessibility permission. If you have no Apple Development certificate, the build is signed
ad-hoc and macOS drops the permission after each rebuild. Reset it with
`tccutil reset Accessibility com.remixtedi.spacesuit` and allow it again.

## Project layout

```
Sources/App/        SwiftUI: menu bar, settings window, one *Pane.swift per page
Sources/Tools/      tool logic, no UI. Compiled into the tests too, so it must not use Sources/App
mcp/                spacesuit-mcp, the stdio MCP helper. Its MCPWire.swift is a symlink to
                    Sources/Tools/MCP/MCPWire.swift, which the app and the helper share
tests/              plain-assert tests; tests/main.swift lists them all
scripts/            build.sh, make-icon.sh
docs/               what Spacesuit is for (PRODUCT.md), how it looks (DESIGN.md), what it protects
                    against (THREAT_MODEL.md)
```

## Making a change

1. Fork the repo and create a branch from `main`.
2. Keep the change focused: one fix or feature per pull request.
3. Add a test for new logic in `Sources/Tools/`. Tests are plain functions that call `check(_:_:)`.
   Add each new test to the `tests` array in `tests/main.swift`; `--test` fails if you forget.
4. Run `scripts/build.sh --test`. It must end with `all tests passed`.
5. For UI changes, run `scripts/build.sh --snapshot` and open `build/Snapshot.app`. It renders every
   page in light and dark mode to PNGs (set `SPACESUIT_SNAPSHOT_DIR` to choose the folder), without
   touching your keys or wallpaper. Attach the relevant PNGs to your pull request.
6. Open a pull request and describe what changed and why. GitHub runs the tests and a build on macOS 26.

### Rules that the build checks

- **Settings search:** every `SearchItem` in `Sources/App/SettingsView.swift` must match a
  `SettingsRow(title:)` or `.searchTarget("…")` on the page it opens. Renaming a setting means updating
  both. `scripts/build.sh --test` fails otherwise.
- **Hardened runtime:** the app must stay signed with the hardened runtime. `build.sh` fails if it isn't.
- **Tests stay off the real system:** the test build points home paths into a temp folder and stops
  if a test changes the real Ctrl+arrow shortcuts or sends a usage signal.
- **MCP helper:** `--test` builds `mcp/` (or reuses a build of the same sources from `~/Library/Caches/spacesuit-build`) and talks to the helper over stdio, checking its tool list and
  that every tool says so when Spacesuit isn't running. A new tool goes in `MCPTool` (MCPWire.swift) and
  `MCPCommand` (MCP.swift). Agents may change whatever the Jetpack, Comms and Visor pages can, on the live
  model (never only in UserDefaults, or the page goes stale), and nothing in Settings › General. A new setting
  on those pages gets a field in its `*_settings` tool and a check in `tests/MCPSettingsTests.swift`.
  An agent must never cause a macOS permission prompt, approves Visor pictures only by name, and trashes
  only pictures it added.
- **Settings keys** start with the tool's name (`jetpack.`, `visor.`, `comms.`, `usage.`, `mcp.`).
- **App icon:** after changing `Sources/App/Helmet.swift`, run `scripts/make-icon.sh` and commit `Resources/`.

### Things to be careful with

- **Private APIs.** Jetpack uses undocumented SkyLight calls and `CGEvent` fields. Visor writes macOS's
  undocumented wallpaper file. Say which macOS versions you tested on.
- **Never leave the user's system broken.** Changes to system shortcuts or the wallpaper must be
  reversible and must not outlive the app (see `SystemShortcuts.swift` and `WallpaperStore.swift`).

## Style

- Follow the code around you. Swift 5 mode, 4-space indentation.
- Comments explain *why*, not *what*.
- Write UI text in plain words that a new user understands without opening docs.

## Borrowed code

If you bring in code from another project, it must have an MIT-compatible licence. Add its notice to
[NOTICE](NOTICE).

## Licence

By contributing, you agree that your contributions are licensed under the [MIT License](LICENSE).

## Code of conduct

This project follows the [Code of Conduct](CODE_OF_CONDUCT.md).
