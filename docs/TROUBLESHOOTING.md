# Troubleshooting

**The escape hatch, first:** pick **GNOME** at the login screen. Nothing about the
GNOME session depends on any of this — the system libinput, libxkbcommon,
libwayland and libstdc++ were never touched. You always have a working desktop to
debug from.

Logs:

| What | Where |
| --- | --- |
| session / compositor | `~/.local/state/hyprland/session.log` (previous run: `.log.1`) |
| build stages | `~/dev/hyprland-build/logs/<project>.log` |
| config errors | `hyprctl configerrors` — **not** the log |

---

## The session doesn't start (straight back to the greeter)

Read the top of `~/.local/state/hyprland/session.log`. The launcher writes what
it decided before exec'ing:

```
=== hyprland-session 2026-09-17T12:39:48-07:00 ===
cards: card1 card2
chosen: card1  driver: nvidia
AQ_DRM_DEVICES=/dev/dri/card1  GBM_BACKEND=nvidia-drm
```

| Log line | Cause | Fix |
| --- | --- | --- |
| `Found no gpus to use, cannot continue` | wrong or unparseable device | check `chosen:` above; if it named the wrong card, override `AQ_DRM_DEVICES=/dev/dri/cardN` in the launcher |
| `chosen: <auto>` and no outputs light up | no connector reported `connected` | `for f in /sys/class/drm/card*-*/status; do echo "$f $(cat $f)"; done` |
| `libseat: Could not take control of session` | you launched it from inside another session | log out and pick Hyprland at the greeter; this cannot work from a terminal |
| `Failed to open DRM device` | user not in `video`/`render`, or the driver failed to load | `groups`, then `dmesg | grep -i -E 'nvidia|drm'` |
| nothing at all in the log | the launcher never ran | `ls -l /usr/share/wayland-sessions/hyprland.desktop /usr/local/bin/hyprland-session` |

If Hyprland starts but you see the error overlay, run `hyprctl configerrors` from
a terminal — config errors do not appear in the log.

To validate the config without logging in at all:

```bash
/opt/hypr/bin/Hyprland --verify-config
```

## Hyprland isn't offered at the login screen

```bash
cat /usr/share/wayland-sessions/hyprland.desktop     # must exist
sudo grep '^Session=' /var/lib/AccountsService/users/$USER
```

The second command needs `sudo`: that directory is `0700 root:root`, and a
non-root `test -f` on it returns false even when the file exists. Re-run
`scripts/05-install.sh` to fix the entry, or add `--no-default-session` if you
want GNOME to stay the default and to pick Hyprland manually.

## No bar / no wallpaper / no notifications

These are `exec-once` entries in `autostart.conf`, so check them individually
inside the session:

```bash
pgrep -a waybar; pgrep -a hyprpaper; pgrep -a mako; pgrep -a hypridle   # one pattern each
waybar                       # run in the foreground to see why it exits
hyprctl reload
```

A plain gradient instead of a picture means the theme has no images: the
Omarchy wallpapers were never fetched (the install was offline, say), or the
theme is local-only like `anduril` and its `WALLPAPER=` file is missing.

```bash
ls ~/.local/share/omarchy-ubuntu/omarchy/              # one dir per Omarchy theme
~/.local/share/omarchy-ubuntu/bin/omarchy-theme-bg-fetch   # ~60 MB, once
~/.local/share/omarchy-ubuntu/bin/omarchy-theme-bg-list    # what the current theme can show
```

Boxes instead of icons in the bar means the Nerd Font is missing:

```bash
fc-list | grep -c 'JetBrainsMono Nerd'      # should be > 0
scripts/05-install.sh                        # re-runs the font install
```

## Screen sharing shows no windows, only screens

Expected. `xdg-desktop-portal-wlr` captures whole outputs, not individual windows
— see [ARCHITECTURE.md](ARCHITECTURE.md#screen-sharing-xdg-desktop-portal-wlr-not--hyprland)
for why `-hyprland` cannot be used on noble.

If sharing does not work at all:

```bash
systemctl --user status xdg-desktop-portal xdg-desktop-portal-wlr
systemctl --user restart xdg-desktop-portal
cat ~/.config/xdg-desktop-portal/hyprland-portals.conf
echo "$XDG_CURRENT_DESKTOP"       # must be Hyprland
```

`XDG_CURRENT_DESKTOP` being wrong is the usual cause: the portal picks its backend
from it, and `autostart.conf` imports it into systemd and D-Bus at startup.

## A keybinding does nothing

```bash
grep -n 'Super\|SUPER' ~/.config/hypr/bindings.conf | grep -i '<the key>'
hyprctl binds | grep -A3 '<the key>'
```

If the bind exists but the app never appears, the app is probably not installed —
check `~/.config/hypr/apps.conf`. Roles with nothing installed are routed through
`omarchy-app`, which notifies instead of failing silently; run it by hand to see
the message:

```bash
~/.local/share/omarchy-ubuntu/bin/omarchy-app messenger
```

## Theme switching leaves something un-themed

```bash
omarchy-theme-set tokyo-night        # prints what it applied
cat ~/.local/state/omarchy-ubuntu/theme
```

Every consumer reads a *generated* file, so a stale component means the reload
step failed rather than the palette being wrong. Restart it:
`pkill -x waybar && waybar &`, `makoctl reload`, `pkill -x hyprpaper && hyprpaper &`.

## A build stage fails

Every stage is idempotent, so fix the cause and resume:

```bash
./install.sh --from 03
```

The failing step prints the last 30 lines of its log and the log path. Common
ones:

| Symptom | Cause |
| --- | --- |
| `refusing to build against stale system libs` | the pkg-config shadowing guard fired — this is the guard working; see [ARCHITECTURE.md](ARCHITECTURE.md#the-pkg-config-prefix-shadowing-trap) |
| `still lacks std::ranges::starts_with` | GCC build produced a compiler without the feature; delete `/opt/gcc16` and re-run `01b-gcc.sh` |
| `error: 'ranges' has not been declared` in stage 02/03 | `/opt/gcc16` missing, so `lib.sh` fell back to `gcc-14`; run `01b-gcc.sh` first |
| meson/cmake "version too old" | stage `01c-buildtools.sh` was skipped |
| out of disk mid-GCC | needs ~15 GB free in `~/dev/hyprland-build` |

`ninja: build stopped` with an out-of-memory kill on a many-core machine: cap the
job count, e.g. `NPROC=8 scripts/03-hyprland.sh` — but note `lib.sh` reads
`nproc`, so export it or lower the value there.

## Undoing everything

```bash
scripts/99-uninstall.sh          # session default, session entry, configs, helpers
scripts/99-uninstall.sh --full   # also /opt/hypr, /opt/gcc16, /opt/cmake, Waybar
```

Your pre-existing configs are restored from
`~/.local/share/omarchy-ubuntu-backup/` using `manifest.tsv`, which records the
real path of each backup. APT packages installed as dependencies are left in
place — they are ordinary noble packages shared with other software.
