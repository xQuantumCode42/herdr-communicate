# Herdr Communicate

Ask another Codex conversation a question or share a summary from the current one. Open **Communicate · Ask / Share** from the Herdr Desktop Command Palette, then choose a Codex terminal in the same Space.

## Install in Herdr Desktop on Windows

1. Read the local Herdr app home `AGENTS.md` and the [user guide](README.md). Use the matching release ZIP or the release source folder with its `install-desktop.ps1`.
2. From the extracted release, run `./install-desktop.ps1` in PowerShell 7. The installer prepares the local service from the installed Codex CLI. If the user supplies a compatible authenticated loopback endpoint, pass it via `-EndpointFile`. Use the user's actual Herdr app home if it is customized.
3. Open **Communicate · Ask / Share** in a local Space. **Open a Communicate Codex tab** opens a new compatible Codex tab. Repeat to get a pair if needed. Confirm that the other tab appears under **Select a target Codex tab**.

The installer adds a single overlay Mod. Preserve the user's layouts, keybindings, running sessions, and drafts during installation. Ask before migrating a working session to a different App Server.
