# Verification status

Honest accounting of what is proven, what is not, and how to check.

## Automated: `tools/verify.sh`

```console
$ tools/verify.sh
...
155 passed, 0 failed, 1 skipped

$ tools/verify.sh --network
...
189 passed, 0 failed, 0 skipped
```

What it actually proves:

| Check | Why it matters |
| --- | --- |
| `bash -n` on all 42 shell files | no syntax error ships |
| `shellcheck -S warning` clean | no unquoted-expansion or `A && B \|\| C` class bug |
| executable bits set | a non-`+x` stage script is a mid-install failure |
| `config.jsonc` parses as JSON — **twice** | once as shipped, once with the battery module enabled, so the laptop `sed` target is proven to still match |
| every listed waybar module is configured | a typo'd module name is a missing bar section |
| every waybar module has a CSS rule | an unstyled module renders wrong only on some themes |
| all 23 palettes define all 14 keys | a missing key emits `rgb()` and hyprlang rejects the file |
| every palette value is 6 bare hex digits | the same value is interpolated into `rgb(x)` *and* `#x` |
| `omarchy.ref` pins a repo and a full commit | a short or branch ref would fetch different wallpapers over time |
| theme + background commands on a sandboxed install | first-background pick, cover scaling, `bg-next` advance and wrap, re-apply keeps your pick, your backgrounds before Omarchy's, gradient fallback, and both wofi pickers mapping a choice back (stub wofi) |
| every palette resolves all 16 ANSI colours + cursor/selection; `ghostty +validate-config` accepts every rendered theme (and the `theme =` line resolves) | a missing colour or bad line leaves the terminal on stale colours |
| `hyprpaper.conf` uses the 0.8 `wallpaper { }` block | hyprpaper 0.8 ignores the old lines silently and draws nothing |
| no duplicate `mods+key` binds | a duplicate silently shadows the earlier bind |
| bind count > 100 | catches a truncated `bindings.conf` |
| **`Hyprland --verify-config` on a sandboxed HOME** | the shipped configs parse under the real 0.56.2 parser, not the installed ones |
| every `$var` used is defined | hyprlang errors at parse time on an undefined variable |
| every referenced `omarchy-*` helper exists | a bar click or bind pointing at nothing |
| no app names outside `apps.conf` | the exact regression that made the original configs machine-specific |
| *(`--network`)* all 25 pinned git tags resolve | an upstream retag/delete breaks the build 40 minutes in |
| *(`--network`)* the Omarchy wallpaper pin resolves, and every upstream theme has a palette and `backgrounds/` | a rewritten upstream history or a renamed theme would leave themes with no wallpapers |
| *(`--network`)* the `colors.toml` copies are byte-identical to the pin, and `omarchy-theme-colors` agrees with Omarchy's own resolver on every colour of every theme | the Ghostty theme is only "Omarchy's" if both hold |
| *(`--network`)* all 4 download URLs return 200 | GCC, Lua, CMake and the Nerd Font |
| *(`--network`)* all 140 APT package names exist | a typo'd package name aborts stage 01 |

## Verified by hand on the reference machine

* Hyprland 0.56.2 built; `RUNPATH` is `/opt/hypr/lib:/opt/gcc16/lib64`, all
  libraries resolve, and **zero** references to the system `libinput`.
* System `libinput` still 1.25.0 and `libxkbcommon` still 1.6.0 — GNOME untouched.
* Hyprland parses every sourced config file with **zero** errors or warnings.
* Every dispatcher used in `bindings.conf` audited against the binary's registry
  (`src/config/legacy/DispatcherTranslator.cpp`).
* Waybar 0.15.0 built; links the **system** libwayland/GTK/libstdc++ with zero
  `/opt/hypr` leakage (one libwayland per process).
* All `omarchy-*` commands pass `bash -n`; the keybinding cheatsheet parses every
  bind with `$app` variables resolved.
* Theme switching regenerates Hyprland + Waybar + wofi + mako + hyprlock +
  ghostty + wallpaper consistently, checked across three themes.
* `omarchy-theme-bg-fetch` against the real pin: 92 wallpapers and 22 previews
  (62 MB) plus 114 thumbnails in ~5 s; a second run is a no-op. On the live
  session the `Super`+`Ctrl`+`Space` bind registers, `hyprctl configerrors` is
  empty, and a theme switch writes its Omarchy wallpaper to `wallpaper.png` at
  3440x1440 in ~1.3 s.
* **hyprpaper actually draws it**, which is a separate claim and was false at
  first: under the pre-0.8 `hyprpaper.conf` it ran with no target (see
  GOTCHAS.md). Proven by `hyprctl layers` listing `hyprpaper` at level 0,
  3440x1440 on DP-5, after the 0.8 config went in.
* Ghostty: `omarchy-theme-colors` output equals Omarchy's own
  `bin/omarchy-theme-color --all` for all 22 themes (56 keys each), and
  `ghostty +validate-config` accepts every rendered theme.

* **Detection**, run against this machine, reproduces the previously hand-written
  configuration exactly: `ghostty`, `chromium`, `nautilus --new-window`,
  `signal-desktop`, `spotify`, `1password`, `gnome-calculator`,
  `ghostty --class=Activity -e btop`; no battery, no touchpad; 2 GPUs.
* **The runtime GPU picker** selects `/dev/dri/card1` — identical to what the
  previously hardcoded `pci-0000:02:00.0-card` by-path resolved to — and sets
  `GBM_BACKEND=nvidia-drm` only because the NVIDIA module is loaded.
* `term_cmd()` output inspected for all seven supported terminals.

## Verified only with a stub

* The Theme and Background pickers' wofi rendering. Their input lines follow
  wofi 1.4.1's `img:<path>:text:<label>` escape (read from its source,
  `src/wofi.c` `parse_images`), and a stub wofi proves each choice maps back
  to the right theme or file. How the thumbnails *look* has not been checked,
  because `grim` hangs on screencopy in this NVIDIA session.

## NOT verified — requires an actual login

* compositor start-up on real hardware
* NVIDIA rendering, VRR, explicit sync
* Waybar, mako, hypridle running in-session
* screen sharing in a real call
* the laptop code paths (battery module, suspend listener, touchpad gesture) —
  the reference machine is a desktop, so those branches are proven by the
  detection functions and the JSON/`sed` round-trip check, not by use

Why this cannot be automated here: Hyprland cannot be launched from inside a
running X11 session (`libseat: Could not take control of session: Device or
resource busy` — the existing session owns the seat), and nesting it is impossible
on noble because the host compositors are too old (aquamarine needs
`wl_compositor` v6 and `xdg_wm_base` v6; weston 13 offers v5 and sway 1.9 offers
v2).

**The full-install path has never been run end-to-end on a genuinely vanilla
machine.** Every ingredient is verified — the package names resolve, the pinned
tags exist, the URLs return 200, the scripts lint clean, the configs parse under
the real parser, and the detection produces the right answers on this hardware —
but "boots to a working desktop on a fresh 24.04 install" is a claim only a fresh
24.04 install can make. Run it in a VM if you want that guarantee before touching
real hardware; note that a VM will exercise the software path but not the NVIDIA
one.

## Checking your own install

```bash
# the config the compositor will actually load
/opt/hypr/bin/Hyprland --verify-config

# isolation: no /opt/hypr leakage into the system, correct RPATH
readelf -d /opt/hypr/bin/Hyprland | grep RUNPATH
ldd /opt/hypr/bin/Hyprland | grep -c '/opt/hypr'
ldd /usr/local/bin/waybar   | grep -c '/opt/hypr'     # must be 0
pkg-config --modversion libinput                      # system copy: still 1.25.0

# in-session
hyprctl configerrors
hyprctl version
for p in waybar hyprpaper mako hypridle; do pgrep -a "$p"; done
hyprctl layers                 # hyprpaper must own a level-0 surface per monitor
```
