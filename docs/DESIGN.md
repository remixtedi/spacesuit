# Design principles

Spacesuit should feel like a page of System Settings with one color of its own. The values live in code:
`Sources/App/Theme.swift` for colors and `Sources/App/Components.swift` for the building blocks. Change them there, never in
a page.

## Color

- **Orange (`Theme.accent`) means look here:** the selected page, the main button, and anything that needs attention, such
  as an error or "Not allowed". There is no separate red. A page shows at most one orange button at a time.
- **Green (`Theme.on`) means on.** Switches and status dots only.
- **Something needs the user:** the banner colors (`bannerBackground`, `bannerBorder`), with a button that fixes it.
- Use a `Theme` color, never a hex value in a page. Every color except those two has a light and a dark value.

## Pages

- A tool's page starts with `PaneHeader`: icon, name, one line on what it does, and the tool's switch.
- Settings are `SettingsRow`s inside a `SettingsGroup`. The row brings the height, the divider and the search target.
- A caption says what changes for the user, in one line. Skip it when the title is enough.
- Every setting can be found with search: add a `SearchItem` with the same title (`scripts/build.sh --test` checks it).
- Settings that do nothing right now are dimmed, not hidden, so the page doesn't jump.

## Text

- Sentence case, short, no jargon: "Stay on empty desktops", not "Suppress Space auto-activation".
- 13 pt for settings, 12 pt for captions.
- Paths through macOS use ›, as in System Settings › Privacy & Security.

## Menu bar

- The icon is a template image, so it follows the menu bar's color. Never color it.
- A hollow visor means every tool is off. The dot means Comms is on but the AirPods aren't in High Stereo.

## Before you call it done

Look at the snapshots of the page in light and dark mode (`scripts/build.sh --snapshot`).
