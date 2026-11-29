# Spacesuit

A free, open-source macOS menu bar app with small tools that change how macOS behaves.

| Tool | What it does |
| --- | --- |
| **Jetpack** | Switches desktops instantly with ⌃← / ⌃→ or a three-finger swipe, with no slide animation. |
| **Visor** | Rotates your wallpaper and shows the same picture on every Space and display. |

Each tool has its own page in the settings window and a switch in the menu bar.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/menu-dark.png">
    <img src="assets/screenshots/menu-light.png" width="560" alt="Spacesuit menu bar dropdown with Jetpack and Visor switches, Next Wallpaper, and Settings">
  </picture>
</p>

### Jetpack

Shows which desktop you're on and switches between them with no slide. Pick keyboard, swipe, or both.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/jetpack-dark.png">
  <img src="assets/screenshots/jetpack-light.png" alt="Jetpack settings page: current desktop strip, keyboard and three-finger swipe switches, and behavior options">
</picture>

### Visor

Shows the current wallpaper, picks the next one from a folder on a timer, and puts it on every Space and display.
It can also search safe-for-work pictures on [wallhaven.cc](https://wallhaven.cc) and save them to that folder.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/visor-dark.png">
  <img src="assets/screenshots/visor-light.png" alt="Visor settings page: now-showing wallpaper preview, Next Wallpaper button, folder, interval, and shuffle options">
</picture>

## Requirements

- macOS 26 or newer (Jetpack's switching needs 26.6+)
- Xcode Command Line Tools (`xcode-select --install`)

## Build

```sh
scripts/build.sh          # build/Spacesuit.app
scripts/build.sh --test   # unit tests
cp -R build/Spacesuit.app /Applications/
open /Applications/Spacesuit.app
```

Jetpack needs Accessibility permission: turn on Spacesuit in System Settings › Privacy & Security ›
Accessibility, then use **Restart Spacesuit** on the Jetpack page.

`build.sh` signs with your Apple Development (or Developer ID) certificate when the keychain has one, so
the permission survives rebuilds. Without one it signs ad-hoc, and macOS ties the permission to that exact
build: after each rebuild the switch in Accessibility still looks on but no longer applies. Then run
`tccutil reset Accessibility com.remixtedi.spacesuit` and allow it again.

## How the tools work

- **Jetpack** posts a synthetic Dock swipe that commits instantly. It is a port of
  [noswoosh](https://github.com/mmathys/noswoosh) (licences in [NOTICE](NOTICE)). It sees only ⌃← / ⌃→ and trackpad swipes.
- **Visor** writes the image into macOS's wallpaper settings file
  (`~/Library/Application Support/com.apple.wallpaper/Store/Index.plist`) under the entry that covers
  all Spaces, then restarts `WallpaperAgent`. The format is undocumented, so a macOS update may break it.
  Visor is off until you turn it on. Before its first change it copies that file to
  `~/Library/Application Support/Spacesuit/`; **Restore** on the Visor page puts your old pictures back.
- **Wallhaven downloads** are the only part of Spacesuit that uses the network, and they are off until you
  turn them on and accept wallhaven.cc's terms. Requests go only to wallhaven.cc over HTTPS, as a guest
  with no API key, cookies or cache. Previews are kept in a temporary folder and deleted when you close
  them, turn the feature off, or quit; a picture reaches your wallpapers folder only when you press Download.

## Shipping a build to other people

A build signed with an Apple Development certificate only runs on your own Mac; Gatekeeper blocks it
anywhere else. To hand it out, sign with a Developer ID Application certificate (`build.sh` then adds the
secure timestamp notarization needs) and notarize it:

```sh
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/build.sh
ditto -c -k --keepParent build/Spacesuit.app build/Spacesuit.zip
xcrun notarytool submit build/Spacesuit.zip --keychain-profile <profile> --wait
xcrun stapler staple build/Spacesuit.app
```

## Layout

```
Sources/App/        SwiftUI: menu bar, settings window, panes, theme
Sources/Tools/      tool logic, no UI (compiled into the tests too)
tests/              plain-assert tests, run by scripts/build.sh --test
assets/screenshots/ README images, exported from the Paper design file
```

## Contributing

Bug reports and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) first. Report security
problems privately as described in [SECURITY.md](SECURITY.md).

## License

MIT. See [LICENSE](LICENSE) and, for borrowed code, [NOTICE](NOTICE).
