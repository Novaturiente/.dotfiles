# AGENTS.md - Dotfiles Repository Guide

## Repository Overview

Personal dotfiles and system configuration for an Arch Linux (CachyOS kernel) setup on a **Lenovo IdeaPad Slim 5** with **Intel Core Ultra 5 (Meteor Lake)** integrated graphics. Managed via GNU Stow for symlink-based deployment and a custom Rust binary (`novarch`) for declarative package management.

**Remote:** `git@github.com:Novaturiente/.dotfiles.git`

## Repository Structure

```
.dotfiles/
├── nova/                  # Home directory configs (deployed via `stow -t ~ nova`)
│   ├── .config/           # XDG_CONFIG_HOME contents (~70 app configs)
│   ├── .fonts/            # Custom fonts (SF Pro Display, Steelfish)
│   ├── .gitconfig         # Git identity: Novaturiente <Novaturiente@proton.me>
│   ├── .novacode/         # novacode agent config: AGENTS.md, settings, mcp.json, skills, package lock
│   ├── .password-store/   # GPG-encrypted passwords (pass)
│   ├── .profile           # Base env vars, XDG dirs, API keys
│   ├── .zprofile          # Login shell overrides
│   ├── .zshrc             # Main shell config (vi mode, zoxide, fzf, atuin)
│   └── .tmux.conf         # Tmux config (backtick prefix, vi mode)
├── scripts/               # Custom utility scripts
│   ├── rofi/              # Rofi menus (calendar, password, window switcher, tv-edit)
│   ├── quickshell/        # Quickshell menu launchers/controllers (bound in hypr/binds.lua)
│   ├── wm.sh              # Compositor shim: same answers under Hyprland and niri
│   └── keybindings/       # Auto-extract keybindings from Hyprland/niri/nvim
├── system/
│   ├── packages/          # novarch TOML package lists (shared + hosts/<hostname>/)
│   ├── system/            # System config files (mirrors /etc structure)
│   │   ├── etc/           # TLP, Ly, PAM, systemd services, udev, earlyoom, zswap
│   │   └── usr/           # /usr/local helpers (howdy-ir-pre, rapl-watts, battery-limit.sh)
│   ├── novarch/setup.sh   # First-boot setup for this laptop
│   ├── novahome/          # Headless home server: setup.sh (stage 1), post-restore.sh (stage 2), packages/ (novarch packages_dir there), system/ (mirrors /), home/ (mirrors novahome:~ — Automation, Immich, Jellyfin config)
│   └── setup.sh           # Entry point: setup.sh novarch | novahome [--post] (default: hostname)
└── .gitignore
```

## Key Tools & Conventions

### Package Management (`system/packages/`)
- **Format:** TOML, one key per file: `packages = ["name", ...]`; comments allowed, `# "name",` = disabled
- **Layout:** top-level files are shared (base-system, terminal-tools, windowmanager, development, work, internet, media, manual-installs, virtualization); `hosts/novarch/hardware.toml` holds this laptop's hardware (no NVIDIA list)
- **novarch** (pacman package, github.com/Novaturiente/novarch) syncs installed packages declaratively. `novarch sync` **removes** any package it owns (state in `~/.local/state/novarch/managed.json`) that no file lists, so declare a package before relying on it; `novarch diff` previews the sync. Run it as the user, never with sudo
- **paru** is the AUR helper

### Dotfile Deployment
- Uses **GNU Stow**: `stow -d ~/.dotfiles -t ~ nova` creates symlinks from `nova/` into `$HOME`
- File paths under `nova/` mirror the home directory structure exactly
- Example: `nova/.config/ghostty/config` → `~/.config/ghostty/config`
- **novacode:** `~/.novacode` stays a real folder (sessions, logins, logs); only the files under `nova/.novacode/` are linked. novacode's own writes (`Always` approvals, `mcp add`, `install`) currently replace those links with real files, so check `ls -l ~/.novacode` and relink after them; `setup.sh` relinks `packages.lock.json` after installing packages

### System Config Deployment
- Files under `system/system/` mirror the `/` filesystem structure
- Deployed as one tree by `system/novarch/setup.sh`: `sudo cp -r system/system/. /`
- **novahome's `~/Automation`:** `system/novahome/home/` holds its hand-written config, refreshed from the server with `scripts/novahome/pull-home.sh`. The repo is **public**: `system/novahome/home.filter` keeps secrets and app state out (restored from `/mnt/storage` instead). Add any new secret file to the filter before pulling, and check `git diff` before committing
- Example: `system/system/etc/tlp.conf` → `/etc/tlp.conf`

## Desktop Environment Stack

Primary session is **Hyprland** with the **Quickshell island** as the shell. The old **niri** session is still in the repo as a fallback and runs the same island (DankMaterialShell was removed); scripts that talk to the compositor go through `scripts/wm.sh` so they run under both. Rows below describe Hyprland; niri differences are noted.

| Layer | Tool | Config Location |
|-------|------|-----------------|
| Window Manager | **Hyprland** (Lua config, `scrolling` layout ported from niri; binds mirror niri's). Fallback: **niri** (`nova/.config/niri/config.kdl`) | `nova/.config/hypr/hyprland.lua`, `binds.lua`, `colors.lua` (generated) |
| Session startup | `hyprland.lua` `hyprland.start` hook: imports env into systemd, starts `hyprland-session.target` (pulls `graphical-session.target`), stops `quickshell-notifications.service` and starts the island (niri's `modules/startup.kdl` does the same). Shutdown hook stops the target | `nova/.config/hypr/hyprland.lua`, `nova/.config/systemd/user/hyprland-session.target` |
| Login Manager | **Ly** (TUI greeter on tty2, `ly@tty2.service`) | `system/system/etc/ly/config.ini` |
| Bar / OSD / Notifications / Polkit / Wallpaper / Spotlight (Mod+D, `island/SpotlightPage.qml`: apps, files via `fd` (folders open as tmux sessions via `scripts/quickshell/tmux-open.sh`), windows, island pages, Mod+T tools, system toggles (`root.systemToggles`), power, bookmarks, sums, web) / Power menu / Clipboard / URL bar / Window switcher / Calendar / Passwords / Keybindings / Toolbox (Mod+T: calculator, timer, stopwatch, alarms in `island/ToolsPage.qml`; alarms saved in `~/.local/state/island/alarms.json`) | **Quickshell island** (`qs -c island`): top-centre pill (floating 6 px below the screen edge, `islandGap` in `shell.qml`) that morphs into pages, driven by `qs -c island ipc call island toggle <page>` (`pass <domain>` via `scripts/quickshell/pass.sh`). List pages share `island/SearchList.qml`; larger pages live in `island/*Page.qml`. Notification popups stack top-right, never in the pill. Owns `org.freedesktop.Notifications` and the polkit agent under Hyprland. These pages don't exist under niri, whose binds call the same IPC | `nova/.config/quickshell/island/` |
| Other menus | **Quickshell** configs `launcher` and `theme` (fallbacks when the island isn't running), started on demand by `scripts/quickshell/*.sh` and quit once closed and idle; Rofi for a few helpers | `nova/.config/quickshell/`, `nova/.config/rofi/` |
| Menu motion / widgets | `common/` QML module: macOS-style motion (`Tokens`, `Anim`: ease-out, no overshoot; token names kept from Material 3), hover/press tint without ripple (`StateLayer`), and the `Styled*` widget set. Ported by hand from [caelestia-shell](https://github.com/caelestia-dots/shell); no compiled plugin. | `nova/.config/quickshell/common/` |
| Idle/Lock | **swayidle**: lock with swaylock (`scripts/lock.sh`) at 5 min, screen off at 10 min, never suspends on idle | `nova/.config/swayidle/config` |
| Screenshots + Screen Record | **waytator** (AUR): `--screenshot`/`--record` binds in both compositors (screen modes pass the focused output; rerun a record bind to stop). Every bind runs it with `INTEL_DEBUG=noccs`: without it Hyprland hands over compressed Meteor Lake buffers and recordings come out as green stripes. Save folder, clipboard and recording audio live in its Preferences (`~/.config/waytator`, not in the repo). `Alt+Print` (window shot) stays grim | `nova/.config/hypr/binds.lua`, `nova/.config/niri/modules/binds.kdl` |
| Clipboard | **cliphist** stores history (`wl-paste --watch cliphist store`, run by the island, which also re-serves the newest image when the clipboard empties, because waytator's editor exits on copy without handing it over); Mod+V → island `clipboard` page. `clip-push.service` (`scripts/clip-push.sh`) is a second watcher that pushes copied images to novahome | `nova/.config/quickshell/island/shell.qml`, `nova/.config/hypr/binds.lua` |

## Reference (read on demand)

`AGENTS-reference.md` holds the detail: shell and terminal, aliases, editors, scripts, system config (TLP, ufw, boot, systemd), theming, notifications, browsers, languages, MIME defaults, hardware.
- **Read** the matching section before touching any of those areas.
- **Update** it in the same change when you alter what it describes. Keep this file to rules and orientation only.

Rules you must know without reading it:
- **Theming:** never hand-edit a generated config (header says "generated by scripts/theme.sh"); edit `system/themes/templates/` or `system/themes/palettes/` and run `scripts/theme.sh <name>`.
- **Notifications:** the island is the notification server under both Hyprland and niri (startup stops `quickshell-notifications.service`, then starts the island). Read the Notifications section before changing that.
- **Compositor calls:** use `scripts/wm.sh` instead of raw `hyprctl`/`niri msg` in shared scripts, so they keep working under both sessions.

## Important Notes

- **Wayland-native:** All scripts assume Wayland (wl-copy, slurp, grim, ydotool, hyprctl / niri msg via `scripts/wm.sh`)
- **Hyprland packages** (`hyprland`, `hyprpm`, `xdg-desktop-portal-hyprland`, `hyprsunset`) are in `manual-installs.toml`; niri stays in `windowmanager.toml`. The `hyprglass` plugin is built into `~/.local/share/hyprglass/` by `scripts/hyprglass.sh build`; rerun it after each Hyprland upgrade, then log out and back in
- **Nerd Fonts required:** Icons used throughout rofi, quickshell, prompts, and terminal configs
- **Sensitive files:** API keys and credentials are stored in `.profile` and `.env` files — never commit actual values
