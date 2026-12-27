# Spacesuit

![Spacesuit: small menu bar tools that change how macOS behaves](.github/social-preview.png)

A free, open-source macOS menu bar app with small tools that change how macOS behaves.

| Tool | What it does |
| --- | --- |
| **Jetpack** | Switches desktops instantly (or at the speed you choose) with ⌃← / ⌃→, a three-finger swipe, or ⌘Tab to an app on another desktop. |
| **Visor** | Rotates your wallpaper and shows the same picture on every Space and display. |
| **Comms** | Keeps AirPods in High Stereo (48 kHz) while the mic is in use, and keeps the mic ready so dictation starts at once. |

Each tool has its own page in the settings window and a switch in the menu bar.

https://github.com/user-attachments/assets/03ecfd3c-d2cd-4864-92f0-f0426c0fbd27

### Jetpack

Shows which desktop you're on and switches between them with no slide. Pick keyboard, swipe, or both.
**Transition speed** brings back a short slide (Fast, Faster, Fastest) if instant feels too abrupt.
**Follow apps to their desktop** makes ⌘Tab or a Dock click on an app on another desktop jump straight there.

### Visor

Shows the current wallpaper, picks the next one from a folder on a timer (a preset or any number of minutes),
and puts it on every Space and display.
It can also search safe-for-work pictures on [wallhaven.cc](https://wallhaven.cc) and save them to that folder.
With **Only use approved pictures** on, files that land in the folder some other way (a browser download,
a script) wait on the Visor page until you approve them or move them to the Trash.

### Comms

When an app uses the AirPods mic, macOS normally drops playback to low-quality call audio. Comms switches
the AirPods to High Stereo instead, so music and calls both sound right. **Instant Mic** keeps the mic open
in the background so dictation starts without the usual delay. Pick a preset (Balanced, Always Ready,
Battery Saver) or set each option yourself. A setup guide opens the first time you turn Comms on, and
**Setup guide** on the Comms page shows it again.

## Install

Paste this into Terminal. It needs macOS 26 or newer (Jetpack's switching needs 26.6+) and a Mac with Apple
silicon, but no Xcode or developer tools:

```sh
curl -fsSL https://raw.githubusercontent.com/remixtedi/spacesuit/main/install.sh | bash
```

[install.sh](install.sh) downloads the latest release, checks its signature, copies Spacesuit to /Applications
and opens it. After that, Spacesuit notifies you when a new version is out, shows it in its menu and in the settings
window, and updates itself when you click **Update** (0.1.0 can't yet: run the command again). **Check for Updates**
in the menu and on the About page looks right away. For the
notification, macOS asks for your permission once; Settings › General shows what you chose. To install somewhere else, end the line with
`| INSTALL_DIR=~/Applications bash`.

Spacesuit isn't notarized by Apple, so macOS blocks the zip from the Releases page if you download it with a
browser. Use the command above instead, or [build it yourself](#build).

Jetpack needs Accessibility permission: turn on Spacesuit in System Settings › Privacy & Security ›
Accessibility, then use **Restart Spacesuit** on the Jetpack page. Comms needs Microphone permission;
macOS asks the first time Comms opens the mic.

## Use with AI agents (MCP)

AI apps that speak the [Model Context Protocol](https://modelcontextprotocol.io), such as Claude Code, can
use Spacesuit's tools. This is off until you turn on **Allow AI agents (MCP)** in Settings › General. Then add
Spacesuit to the AI app from **Connect an AI app** on the same page:

- **Claude Code** and **Codex**: each row shows the exact command. **Add** runs it, **Remove** takes it out
  again, and the row says whether Spacesuit is added. **Copy** puts the command on the clipboard instead.
- **Claude Desktop**: **Copy JSON** and paste it into Claude's config file (**Open config file** opens it),
  then restart Claude. Other MCP apps take the same JSON. Spacesuit never edits that file.

Nothing changes in another app's settings until you click Add or Remove. To do it by hand (change the path if
Spacesuit isn't in /Applications):

```sh
# Claude Code. --scope user makes it work in every project, not just the current folder.
claude mcp add --scope user spacesuit -- /Applications/Spacesuit.app/Contents/MacOS/spacesuit-mcp
# Codex (saved in ~/.codex/config.toml)
codex mcp add spacesuit -- /Applications/Spacesuit.app/Contents/MacOS/spacesuit-mcp
```

For Claude Desktop, add this to `~/Library/Application Support/Claude/claude_desktop_config.json`:

```json
{ "mcpServers": { "spacesuit": { "command": "/Applications/Spacesuit.app/Contents/MacOS/spacesuit-mcp" } } }
```

| Tool | What it does |
| --- | --- |
| `list_desktops` | Lists the desktops on each display and which one is showing. Read-only. |
| `switch_desktop` | Switches to a desktop by its number, or one step left or right. Needs Jetpack on. |
| `jetpack_settings` | Reads or changes Jetpack's settings: on/off, keyboard, swipe, speed, follow apps, empty desktops, macOS shortcuts. |
| `comms_status` | Says what Comms is doing with the AirPods. Read-only. |
| `engage_high_stereo`, `release_high_stereo` | Turn Comms on or off, like the Shortcuts actions. With no AirPods connected, Comms stays on and waits for them. |
| `comms_settings` | Reads or changes Comms' settings: preset, Instant Mic, idle pause, sleep and lock, notifications, auto-on, headset. |
| `visor_status` | Says whether Visor rotates, which picture is showing and which pictures wait for approval. Read-only. |
| `next_wallpaper` | Shows the next picture. |
| `restore_wallpaper` | Puts back your wallpapers from before Visor and turns rotation off until you turn it on again. |
| `visor_settings` | Reads or changes Visor's settings: rotation, folder, interval (1 minute to a week), shuffle, approved-only, Wallhaven off. |
| `approve_pictures`, `trash_pictures` | Approve pictures waiting for approval, or move them to the Trash. |
| `add_pictures` | Copies picture files into the wallpapers folder. With approved-only on, they wait for approval. |

Agents can change every setting on the Jetpack, Comms and Visor pages, and the page shows each change at once.
They can't change Settings › General, and they can't turn Wallhaven downloads on: that needs you to accept
wallhaven.cc's terms in Spacesuit.

- **Approving pictures:** an agent approves pictures only by name, one call per choice. Pointing Visor at a
  folder, turning **Only use approved pictures** on or adding pictures approves nothing when an agent does it
  (it does when you do it on the Visor page). With that switch on, an agent can still approve what it names.
- **No permission prompts:** agents can't do anything that would make macOS ask you for a permission. Visor's
  folder can't be in Desktop, Documents, Downloads, iCloud Drive, `~/Library` or an external volume, and
  pictures can't be added from there. Instant Mic, AirPods notifications and Jetpack can't be turned on until
  you've allowed the microphone, notifications or Accessibility.
- **Added pictures** must be real JPEG, PNG or HEIC files of at most 200 MB; the reply lists what was skipped.
- **Trash:** an agent can trash only pictures it added with `add_pictures` since Spacesuit started. Every
  other picture only you can trash, on the Visor page.

The AI app starts `spacesuit-mcp`, a small helper inside Spacesuit.app, and talks to it over stdin and
stdout. The helper passes each call to the running Spacesuit through a socket in
`~/Library/Application Support/Spacesuit/MCP/` that only your user account can open, so the work and the
permissions stay with Spacesuit. Nothing listens on the network. While Spacesuit isn't running or the switch
is off there is no socket, and every tool answers with an error that says so. The helper is built with the
[MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk) (licences in [NOTICE](NOTICE)); the app
itself has no dependencies.

## Build

You need macOS 26 or newer and the Xcode Command Line Tools (`xcode-select --install`).

```sh
scripts/build.sh             # build/Spacesuit.app
scripts/build.sh --test      # unit tests
scripts/build.sh --install   # build, copy to /Applications and open it
```

The first build downloads the MCP Swift SDK for the helper in `mcp/`; later builds work offline.
`--install` quits a running Spacesuit first, replaces `/Applications/Spacesuit.app` and opens the new one.
Set `INSTALL_DIR` to install somewhere else, for example `INSTALL_DIR=~/Applications`. To try a build
without installing it, run `open build/Spacesuit.app`.

`build.sh` signs with your Apple Development (or Developer ID) certificate when the keychain has one, so
the permission survives rebuilds. Without one it signs ad-hoc, and macOS ties the permission to that exact
build: after each rebuild the switch in Accessibility still looks on but no longer applies. Then run
`tccutil reset Accessibility com.remixtedi.spacesuit` and allow it again.

## How the tools work

- **Jetpack** posts a synthetic Dock swipe that commits instantly. It is a port of
  [noswoosh](https://github.com/mmathys/noswoosh) (licences in [NOTICE](NOTICE)). It sees only ⌃← / ⌃→, trackpad swipes and which app is in front. App follow and the speed slider
  use the technique from [Space Rabbit](https://github.com/Tahul/space-rabbit).
- **Visor** writes the image into macOS's wallpaper settings file
  (`~/Library/Application Support/com.apple.wallpaper/Store/Index.plist`) under the entry that covers
  all Spaces, then restarts `WallpaperAgent`. The format is undocumented, so a macOS update may break it.
  Visor is off until you turn it on. Before its first change it copies that file to
  `~/Library/Application Support/Spacesuit/`; **Restore** on the Visor page puts your old pictures back.
  Visor only uses files whose first bytes are a JPEG, PNG or HEIC header, and skips symlinks. Approved
  pictures are kept as SHA-256 hashes of their contents in `~/Library/Application Support/Spacesuit/Approved pictures.json`,
  so a file swapped in under an approved name isn't used. This guards against accidents, not against
  software running as you, which could edit that file too. `Picture hashes.json` next to it remembers the paths and
  hashes of the pictures in the folder, so the waiting list needn't read them all after each launch. It is never
  enough to approve or show a picture, and is deleted when you turn off **Only use approved pictures**.
- **Comms** was inspired by [pods](https://github.com/superultrainc/pods). It
  sets private CoreAudio properties on the AirPods (`btfo` picks A2DP or Stereo HFP), so a macOS update may
  break it. Instant Mic holds the input open with an IOProc that reads no audio: nothing is recorded or
  saved. Comms uses no network. It is off until you turn it on, and quitting Spacesuit
  puts the AirPods back in normal mode.
- **Anonymous usage count.** So the developer can see how many people use Spacesuit, the app sends one
  signal a day to [TelemetryDeck](https://telemetrydeck.com) (`nom.telemetrydeck.com`, over HTTPS). The
  signal holds a random ID made only for this and nothing else: no settings, file names, device details
  or anything about you. Like any server, TelemetryDeck sees your IP address; it says it does not store
  it. Turn it off in Settings › General › Privacy: that also deletes the random ID.
- **Updates.** At launch and then once a day, Spacesuit asks GitHub (`api.github.com`, over HTTPS) for the newest
  version. It sends nothing about you, but GitHub sees your IP address. When you click **Update**, it runs the
  same [install.sh](install.sh) from inside the app, which refuses a download that isn't signed with the
  release certificate. Turn the daily check off in Settings › General › App. Builds you make yourself never check.
- **Wallhaven downloads** are the only other part of Spacesuit that uses the network, and they are off until you
  turn them on and accept wallhaven.cc's terms. Requests go only to wallhaven.cc over HTTPS, as a guest
  with no API key or cookies, and nothing cached between visits. Thumbnails stay in memory (about 12 MB at most, plus the pictures on and just off screen)
  and previews in a temporary folder; both are deleted when you close them, turn the feature off, or quit.
  A picture reaches your wallpapers folder only when you press Download.

## Releasing

1. Raise the number in [VERSION](VERSION), add a section for it to [CHANGELOG.md](CHANGELOG.md) (people see it in the
   app after the update, and on the GitHub release) and merge that to `main`: the last part for fixes (0.1.1), the middle
   one for new features (0.2.0). The build number is the commit count, so it goes up by itself.
2. On an up-to-date `main`, run `scripts/build.sh --release`. It stops if that version is already published,
   signs with the self-signed "Spacesuit Release" certificate, makes `build/Spacesuit.zip` and prints the
   commands for the next two steps.
3. Install that zip with the printed `install.sh` command and check that the app works.
4. Publish it with the printed `gh release create` command. `install.sh` picks it up at once.

Keep a backup of the "Spacesuit Release" certificate and its private key (export it from Keychain Access as a
.p12). Installed copies accept only updates signed with it, so with a new one nobody's Spacesuit can update itself:
everybody has to run the install command again. macOS also ties the Accessibility and microphone permissions to it,
so they have to allow those again too.

## Layout

```
Sources/App/        SwiftUI: menu bar, settings window, panes, theme
Sources/Tools/      tool logic, no UI (compiled into the tests too)
mcp/                spacesuit-mcp, the MCP helper (SwiftPM; shares Sources/Tools/MCP/MCPWire.swift)
tests/              plain-assert tests, run by scripts/build.sh --test
docs/               product and design principles, threat model
```

## Contributing

Bug reports and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) first. Report security
problems privately as described in [SECURITY.md](SECURITY.md).

## License

MIT. See [LICENSE](LICENSE) and, for borrowed code, [NOTICE](NOTICE).
