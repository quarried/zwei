---
icon: arrow.down.circle
summary: How Zwei checks for and installs new versions, and how packages are updated.
---
# Updates

Zwei checks for a new version and tells you when one is out. Builtin packages ship inside the app and update with it. Packages you installed from git update separately.

## Update Zwei

- Choose **Check for Updates** in the menu bar or launcher to see the available version and start the installation.
- **Update Details** shows the installed version, release notes from the last check and any recent error. Check again here even if notifications are off.
- **Update Zwei** checks and installs in one step. If you’re on 0.2.1, run this once to get the automatic update fix.
- In Terminal, run `zwei update`. Use `zwei update --check` to check only or `zwei update --force` to reinstall the latest version.

**0.3.1 and later keep your configuration.** If you upgraded to 0.3.0 and need to recover `init.lua` and `init.lua.bak`, look for **Zwei Config before 0.3.0** in Trash or your config folder. That version reset the configuration once and kept workflows, installed packages and data.

Save open edits before installing. Zwei checks the archive for your Mac against its SHA-256 checksum, verifies the app and helper, then quits and replaces the running app. If the new app doesn’t respond, open it in Finder. Run `zwei update` in Terminal to see detailed errors.

For Developer ID installations, Zwei checks that the old and new apps recognize each other’s signing identity before it quits. See [Permissions after an update](permissions.md#after-an-update).

If Zwei can’t verify the installed app, updates stop before replacing it. Reinstall manually from a trusted copy. A successful repair keeps the damaged bundle and prints its location in Terminal.

When a release has no archive for your Mac, a source installation can build it locally. Allow a few minutes and 4 GB free. You need the macOS 26 SDK, Swift 6.2 or later and Rust 1.88 or later with rust-docs. Check `~/Library/Logs/Zwei/install.log` for build errors. A Developer ID installation needs a signed update from the same team. For Homebrew installations, run `brew upgrade --cask zwei`.

Zwei reuses the latest verified archive and build caches under `~/Library/Caches/Zwei`. Run the source installer with `--clean` to rebuild from scratch.

## Settings

Open Settings and search for Updates.

| Setting | Key | Default |
| --- | --- | --- |
| Check for Updates Automatically | `updates.check` | on |
| Install Updates Automatically | `updates.auto` | off |
| Update Feed | `updates.feed` | empty (GitHub releases) |

Automatic checks run 30 seconds after launch and then every 6 hours. Zwei announces each available version once and keeps its status in the launcher. With **Install Updates Automatically** on, Zwei installs without asking, and tries again at the next check if an install fails.

## Update packages

Packages are never updated automatically. Run `zwei pkg update` to pull every package installed from git, or `zwei pkg update <name>` for one. Linked folders (`zwei pkg add ./folder`) are left alone. Zwei reloads when something changed. See [Packages](packages.md).

## Remove Zwei

`zwei uninstall` removes the app and the `zwei` command. `zwei uninstall --purge` also moves recognized settings, package and data folders to the Trash. Review any folders Zwei reports keeping. If you installed with Homebrew, use `brew uninstall --cask zwei`.
