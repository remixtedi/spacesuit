# Product principles

Spacesuit is a menu bar app with small tools that fix the parts of macOS that get in your way. It is for people who
use their Mac all day and want it to stop interrupting them.

## What we build

- **One tool, one job.** Jetpack switches desktops, Visor handles the wallpaper, Comms handles AirPods sound. An idea
  that fits none of them is a new tool or a no, not another setting on an existing page.
- **Every tool can be turned off**, and does nothing while it is off.
- **Small on purpose.** The app itself has no dependencies. A setting has to earn its place: pick a good default first.

## How it behaves

- **Leave the Mac as we found it.** Whatever a tool changes in macOS can be undone and doesn't outlive the app:
  quitting gives back Ctrl+arrow and the AirPods' normal mode. Visor's wallpaper is the exception. It stays, and
  **Restore** brings the old one back.
- **Ask late.** Ask for a permission when the user turns on what needs it, and say why. The one permission nobody
  turns something on for, update notifications, waits for a calm moment.
- **Fast and light.** It runs all day, so idle CPU, memory and battery use count as much as features.
- **Say what is wrong, and what to do.** An error names the next step.
- **Plain words.** A new user understands every label without opening the docs.

## Privacy

- Nothing is recorded, and there are no accounts.
- The app uses the network for three things: the update check, one anonymous usage signal a day, and Wallhaven. The
  first two can be turned off. Wallhaven is off until the user accepts its terms.
- Anything new that uses the network needs a switch and a line in the README.

## AI agents

- MCP is off until the user turns it on.
- Agents can do what the Jetpack, Comms and Visor pages can, with the limits in [THREAT_MODEL.md](THREAT_MODEL.md).
  Settings › General belongs to the user.
