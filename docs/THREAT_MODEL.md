# Threat model

What Spacesuit protects against, what it doesn't, and the rules that follow. To report a problem, see
[SECURITY.md](../SECURITY.md).

## What is worth attacking

- **The Accessibility permission.** It lets an app watch and send input for the whole Mac. This matters most.
- **The microphone permission**, when Comms' Instant Mic is used.
- **The update path**, which replaces the app on every user's Mac.
- **The user's files:** pictures, macOS's wallpaper settings and Claude Code's config, which can hold secrets.

## What we protect against

| Threat | Protection |
| --- | --- |
| A tampered or fake update | `install.sh` refuses a download that isn't signed with the release certificate. The app runs its own copy of that script, not a downloaded one. |
| Code loaded into Spacesuit to use its permissions | Hardened runtime, checked by `build.sh`. |
| Bad answers from the network | HTTPS only. Wallhaven requests, redirects included, stay on wallhaven.cc and have a size limit, and a picture must arrive as an image. The usage signal follows no redirects. |
| A crafted or unwanted file in the wallpapers folder | Only regular files that start like a JPEG, PNG or HEIC are used, never symlinks. With **Only use approved pictures** on, a picture is approved by its contents, not its name. |
| An AI agent that is wrong, or was tricked by something it read | The agent rules below. |
| Another user account on the same Mac | The MCP socket is in a folder only its owner can open, and callers running as another user are refused. |

## What we don't protect against

Don't add code for these, and don't report them as findings:

- **Software already running as the user, or as an administrator.** It can edit Spacesuit's settings and approvals, and
  call the MCP socket while MCP is on. The approvals list guards against accidents, not against this.
- **A stolen release certificate, or a taken-over GitHub account.** The first install trusts GitHub, because the script
  and the certificate it checks for come from the same place. Later updates trust the certificate.
- **An older release offered as an update.** `install.sh` checks who signed the download, not its version.
- **Someone with the unlocked Mac in front of them.**
- **macOS changing a private API.** That breaks a tool. It is a bug, not a security problem.

## Rules for AI agents (MCP)

- Off by default, and no socket exists while it is off. Nothing listens on the network.
- An agent never causes a macOS permission prompt, so it can't reach folders macOS guards with one.
- It approves pictures only by name, and trashes only pictures it added itself.
- It can't change Settings › General or accept wallhaven.cc's terms.
- Errors don't tell it whether a file it may not use exists.

## Rules for changes

- A new permission, entitlement, network host or MCP tool needs a line here in the same pull request.
- Treat everything from the network, the wallpapers folder and the MCP socket as untrusted: check it before you use it,
  and limit its size.
- Run other programs by full path with an argument list, never a shell command built from outside text.
- Tests never touch the real system: guard such calls with `isTestBuild`.
