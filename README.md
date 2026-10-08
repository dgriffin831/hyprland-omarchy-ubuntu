# Omarchy-style Hyprland on Ubuntu 24.04

A complete, reproducible [Hyprland](https://hypr.land) desktop for **Ubuntu 24.04 LTS
(noble)**, built entirely from source into an isolated prefix, styled and keymapped
after [Omarchy](https://omarchy.org).

It installs **alongside GNOME**. GNOME is left completely intact, keeps using every
system library it used before, and stays selectable at the login screen — so a
failed Hyprland session is a one-click fallback, not a broken machine.

```bash
git clone git@github.com:dgriffin831/hyprland-omarchy-ubuntu.git
cd hyprland-omarchy-ubuntu
./install.sh
```

Then log out and pick **Hyprland** at the greeter. Budget 60–150 minutes: most of
it is building GCC 16, which Hyprland 0.56 requires and noble does not have.

---

## What you get

| | |
| --- | --- |
| Compositor | Hyprland 0.56.2 (source), dwindle layout, blur, VRR |
| Bar | Waybar 0.15.0 in Omarchy's three-section layout |
| Menu | `omarchy-menu` (wofi) — apps, capture, style, system |
| Launcher | wofi `drun` |
| Notifications | mako, with a do-not-disturb mode |
| Lock / idle | hyprlock + hypridle |
| Wallpaper | hyprpaper; each theme's Omarchy wallpapers, cycled with a picker |
| Themes | all 22 Omarchy themes (+ `anduril`), switched live across every component, Ghostty included |
| Keymap | 138 binds ported 1:1 from the Omarchy manual |
| Screen share | works in Chrome/Zoom/Meet via `xdg-desktop-portal-wlr` |
| Rollback | `scripts/99-uninstall.sh` |

The bindings you will use first:

| Keys | Action |
| --- | --- |
| `Super`+`Return` | terminal |
| `Super`+`Space` | Omarchy menu |
| `Super`+`Alt`+`Space` | app launcher |
| `Super`+`K` | searchable cheatsheet of every bind |
| `Super`+`W` / `Q` | close window |
| `Super`+`F` | fullscreen |
| `Super`+`1..5` | workspaces |
| `Super`+`C` / `X` / `V` | copy / cut / paste — *including in terminals* |
| `Super`+`Ctrl`+`Shift`+`Space` | theme picker (with Omarchy's previews) |
| `Super`+`Ctrl`+`Space` | background picker for the current theme |
| `Super`+`Escape` | session / power menu |
| `Print` | region screenshot |

## What this is, and is not

**Omarchy itself cannot be installed here.** Omarchy is an Arch Linux
distribution (pacman/AUR), and current Omarchy is no longer a dotfile bundle: it
ships its own compositor shell (`omarchy-shell`, a Quickshell process drawing the
bar, menu, notifications, OSD and lock screen), a Lua Hyprland config layer
(`hl.config{}`), and hundreds of `omarchy-*` commands built on a plugin IPC
surface.

So this **reproduces the Omarchy experience** with native, portable pieces:

| Omarchy | Here |
| --- | --- |
| Hyprland (Arch package) | Hyprland 0.56.2 built from source into `/opt/hypr` |
| `omarchy-shell` bar (Quickshell) | Waybar 0.15.0, same three-section layout |
| Omarchy menu (Quickshell) | `omarchy-menu` (wofi), same routes |
| Omarchy Lua config | native `hyprland.conf` split into topic files |
| Omarchy theme system | `omarchy-theme-set` + 23 palettes + Omarchy's wallpapers |
| Omarchy hotkeys | ported 1:1 from the Omarchy manual |

Deliberately out of scope (this was built as "core desktop"): the Omarchy app
suite (LazyVim config, lazygit/lazydocker, PWA web apps), the `hyprscrolling`
layout plugin, Herdr, reminders/notices, dictation and text extraction.

## Requirements

* Ubuntu 24.04 LTS (noble), x86_64
* ~15 GB free for the build tree, ~5 GB for `/opt`
* `sudo`, network access to GitHub and freedesktop.org
* Any GPU with a working Mesa or NVIDIA driver — the card, the connector layout
  and the vendor environment are all detected, not configured

Newer or older Ubuntu releases are untested: the pinned library versions exist
specifically to paper over *noble's* gaps, and a newer release needs fewer of
them, not more.

## Install

`./install.sh` runs seven stages in order. Every stage is idempotent, so if one
fails you fix the cause and resume:

```bash
./install.sh --list                  # what the stages are
./install.sh --from 03               # resume after a failure
./install.sh --only 05               # just re-apply configuration
./install.sh --no-default-session    # don't make Hyprland the GDM default
```

| Stage | What it does |
| --- | --- |
| `01-deps.sh` | APT build + runtime dependencies (no PPAs) |
| `01b-gcc.sh` | GCC 16.2.0 → `/opt/gcc16` — the long one |
| `01c-buildtools.sh` | pinned CMake 3.31.12 + Meson 1.12 → `/opt` |
| `02-prereqs.sh` | base libs noble ships too old → `/opt/hypr` |
| `03-hyprland.sh` | hyprwm stack + Hyprland 0.56.2 → `/opt/hypr` |
| `04-desktop.sh` | Waybar 0.15.0 (system libs) + hyprpicker |
| `05-install.sh` | configs, Nerd Font, session entry, portals, theme |

Nothing installs a PPA and nothing replaces a system library. See
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for why that matters and how it is
enforced.

## Uninstall

```bash
scripts/99-uninstall.sh          # restore GNOME as default, remove configs
scripts/99-uninstall.sh --full   # also delete /opt/hypr, /opt/gcc16, /opt/cmake...
```

Your pre-existing `~/.config/hypr`, `waybar`, `wofi` and `mako` are backed up on
install and restored on uninstall.

## Repository layout

```
install.sh              one-shot orchestrator with preflight checks
scripts/
  lib.sh                shared build env, RPATH policy, prefix-shadowing assertion
  lib-detect.sh         hardware + application detection
  01-deps.sh 01b-gcc.sh 01c-buildtools.sh 02-prereqs.sh
  03-hyprland.sh 04-desktop.sh 05-install.sh 99-uninstall.sh
config/
  hypr/                 hyprland.conf split into topic files
  session/              the wayland-session launcher (GPU selection lives here)
  waybar/ wofi/ mako/   bar, launcher and notification styling
  themes/               23 palettes (tokyo-night default), Omarchy colors.toml copies, omarchy.ref pin
  bin/                  the omarchy-* commands
docs/                   architecture, gotchas, customizing, troubleshooting
skills/                 an agent skill that drives the install for you
tools/verify.sh         repo self-check (155 offline / 189 with --network)
tools/import-omarchy-colors.sh   re-copy Omarchy's colors.toml files at the pin
```

## Customizing

Three files are yours and are never overwritten by a re-install:

| File | For |
| --- | --- |
| `~/.config/hypr/apps.conf` | which terminal / browser / editor each bind opens |
| `~/.config/hypr/monitors.conf` | resolution, refresh rate, scale, position |
| `~/.config/hypr/local.conf` | anything else — sourced last, so it wins |

See [docs/CUSTOMIZING.md](docs/CUSTOMIZING.md).

## Documentation

| | |
| --- | --- |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | the isolation guarantee, the version-gap table, build order |
| [docs/GOTCHAS.md](docs/GOTCHAS.md) | every trap found the hard way, with the source reference |
| [docs/CUSTOMIZING.md](docs/CUSTOMIZING.md) | apps, monitors, themes, keybindings, laptops |
| [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) | it won't start / no bar / no screen share |
| [docs/VERIFICATION.md](docs/VERIFICATION.md) | what is proven, what needs a login, how to check |
| [docs/MACHINE.md](docs/MACHINE.md) | the reference machine this was developed on |

## Agent skill

`skills/hyprland-omarchy-ubuntu/` is a Claude Code / agent skill that installs
this on a fresh machine, verifies each stage, and knows the failure modes:

```bash
skills/link.sh          # symlink it into ~/.claude/skills
```

Then ask your agent to *"install the Omarchy Hyprland desktop"*. See
[skills/hyprland-omarchy-ubuntu/SKILL.md](skills/hyprland-omarchy-ubuntu/SKILL.md).

## Verifying a checkout

```bash
tools/verify.sh              # 100+ offline checks: syntax, JSON, config parse,
                             # theme completeness, duplicate binds, cross-refs
tools/verify.sh --network    # + every pinned git tag, download URL, APT package
```

## Licence

MIT — see [LICENSE](LICENSE). Hyprland, Waybar, Omarchy and everything else built
or packaged here carry their own upstream licences.
