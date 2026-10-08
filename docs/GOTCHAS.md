# Gotchas

Everything here cost real debugging time. Each entry states the symptom, the
cause, and the source reference that proves it.

---

## Hyprland 0.56 redesigned `windowrule` / `layerrule` syntax

**Symptom:** every rule line errors with `invalid field float: missing a value`,
while the log looks clean.

The v2 form (`windowrule = float, class:^(foo)$`) is **gone**. Every element must
now be a `key value` pair, and match conditions are prefixed `match:`:

```ini
windowrule = float true, match:class ^(pavucontrol)$
windowrule = size 1200 800, match:class ^(Activity)$
layerrule  = blur true, match:namespace ^(waybar)$
```

Effect names are snake_case: `no_blur`, `no_initial_focus`, `no_focus`,
`idle_inhibit`, `suppress_event`.

Valid match props (`Rule.cpp:74`): `class content float focus fullscreen
fullscreen_state_client fullscreen_state_internal group initial_class
initial_title modal namespace pin tag title workspace xdg_tag xwayland`.
Effects come from `WindowRuleEffectContainer.cpp` and
`layerRule/*EffectContainer.cpp`.

Also **removed** in 0.56 and silently erroring if present:

| Removed | Replacement |
| --- | --- |
| `gestures { workspace_swipe = ... }` | `gesture = <fingers>, <direction>, <action>` |
| `misc:vfr` | handled internally |
| `misc:new_window_takes_over_fullscreen` | — |
| `dwindle:pseudotile` | the `pseudo` dispatcher / window rule |

---

## Config errors do NOT appear in the log

**Symptom:** you grep the startup log for `ERR ]`, find nothing, and conclude the
config is fine — while the on-screen error overlay is full of them.

Config errors surface through **`hyprctl configerrors`** and the overlay, not the
log. Check that, or `Hyprland --verify-config`, which validates without needing a
seat and is what `tools/verify.sh` and `05-install.sh` use.

---

## `AQ_DRM_DEVICES` is COLON-separated

**Symptom:** `Found no gpus to use, cannot continue` — the compositor dies
instantly at login, so you get bounced straight back to the greeter.

A PCI by-path device name contains colons:

```
/dev/dri/by-path/pci-0000:02:00.0-card
```

aquamarine splits `AQ_DRM_DEVICES` on `:`, producing
`/dev/dri/by-path/pci-0000`, `02`, `00.0-card`, fails to canonicalize all three,
and gives up. Verified against `aquamarine/src/backend/drm/DRM.cpp:205`:

```cpp
CVarList explicitDevices(explicitGpus, 0, ':', true);
```

`config/session/hyprland-session` therefore resolves the stable by-path symlink
to a colon-free `/dev/dri/cardN` at start-up — keeping the robustness of by-path
naming without tripping the separator.

---

## `$PATH` in an `env =` line silently breaks the whole session

**Symptom:** every process in the session has a broken `PATH`; commands that
exist are "not found".

hyprlang treats `$PATH` as a **config variable**, not a shell expansion. So

```ini
env = PATH,/opt/hypr/bin:$PATH      # WRONG
```

sets a literal `/opt/hypr/bin:$PATH` (or `/opt/hypr/bin:`, if `$PATH` is
undefined as a hyprlang var) for everything.

`hyprland-session` exports `PATH` in the shell before `exec`ing Hyprland, and
children inherit it.

---

## `/var/lib/AccountsService/users` is `0700 root:root`

**Symptom:** the installer "creates" a fresh AccountsService record and your
existing keys (`Icon=`, `[InputSource0]`, language settings) vanish.

As a non-root user, `[[ -f /var/lib/AccountsService/users/$USER ]]` reports
**false** even when the file exists, because the *directory* is unreadable. A
script that trusts that will happily write a new file over the old one.

Every test and read of that path in `05-install.sh` and `99-uninstall.sh` goes
through `sudo` — including `sudo test -f`.

---

## The pkg-config / CMake prefix-shadowing trap

**Symptom:** the build links fine, then fails on an undefined symbol; or worse,
runs against a library two years older than the one pkg-config reported.

Covered in detail in [ARCHITECTURE.md](ARCHITECTURE.md#the-pkg-config-prefix-shadowing-trap).
Short version: `pkg_check_modules()` builds CMake's library search hints in
**module order**, so a system module listed first puts `/usr/lib` ahead of
`/opt/hypr/lib`. `assert_prefix_libs()` in `scripts/lib.sh` fails the build if
that happened.

---

## `hyprland-dialog` is missing, so ANRManager never starts

**Symptom:** `hyprland-dialog missing from PATH, cannot start ANRManager` in the
log, and no "application is not responding" prompt ever appears.

`hyprland-dialog` comes from `hyprland-qtutils`, which needs Qt6 >= 6.5; noble
ships 6.4.2, so it cannot be built. `config/bin/hyprland-dialog` is a
zenity-backed shim implementing the documented contract
(`Hyprland/src/helpers/AsyncDialogBox.cpp:103`):

```
hyprland-dialog --title <t> --text <x> --buttons "A;B;C"
```

The chosen label goes to stdout. Hyprland compares it with
`std::string::starts_with` (`ANRManager.cpp:216`), so a trailing newline is fine,
but the label text must match exactly.

**`ANRManager` and the cursor backend are initialised once at compositor
start-up**, so changes to either take effect on the next **login**, not on
`hyprctl reload`.

---

## Hyprland cannot be launched from inside a running X11 session

**Symptom:** `libseat: Could not take control of session: Device or resource busy`

The existing session owns the seat. You cannot test-launch the compositor from a
terminal inside GNOME/X11 — you have to log out and log in.

Nesting it inside another compositor does not work on noble either: aquamarine
requires `wl_compositor` v6 and `xdg_wm_base` v6, while noble's weston 13 offers
`wl_compositor` v5 and sway 1.9 offers `xdg_wm_base` v2.

This is why `tools/verify.sh` leans on `--verify-config` and static checks: they
are the parts that *can* be proven without a login.

---

## wofi resolves `@import` relative to the working directory

**Symptom:** the launcher and menus render **fully transparent** — unreadable.

Waybar resolves `@import url("colors.css")` relative to its own stylesheet. wofi
does not: it resolves relative to the *process* working directory, so the import
only works when cwd happens to be `~/.config/wofi`. When it fails,
`@define-color` never loads, `@bg` is undefined, GTK drops `background-color`
entirely, and you get a transparent window.

`omarchy-theme-set` therefore **inlines** the colours into `wofi/style.css` from
`templates/wofi-style.css.in` instead of importing them.

---

## hyprpaper 0.8 silently ignores a pre-0.8 config

hyprpaper 0.8 dropped `preload = <path>` and the one-line
`wallpaper = <monitor>, <path>`. It does **not** report them as errors: it
starts, parses cleanly, logs `Monitor DP-5 has no target: no wp will be created`
(only with `--verbose`), and keeps running with nothing on screen. So
`pgrep hyprpaper` says it is fine while the desktop shows no wallpaper. The 0.8
form is a block, and an empty `monitor` matches every output:

```ini
wallpaper {
    monitor =
    path = ~/.config/omarchy-ubuntu/wallpaper.png
    fit_mode = cover
}
```

The real test is a layer surface: `hyprctl layers` must list `hyprpaper` at
level 0 at the monitor's size. `tools/verify.sh` rejects the old syntax.

---

## gawk 5.2.1 double-frees on a missing array element passed to a function

**Symptom:** `omarchy-theme-colors anduril` aborts with `double free or
corruption` in CI, yet works on the workstation.

The workstation's `awk` is mawk; GitHub's ubuntu-24.04 image has gawk 5.2.1 as
`awk`. In gawk 5.2.1 a bare read of a missing element (`C["b"]`) creates an
untyped element; pass it into a function and later assign that key through
another call, and gawk frees it twice. Two lines reproduce it:

```bash
gawk 'function al(k,f){ d(k, C[f]) } function d(k,v){ if (C[k]=="") C[k]=v }
      BEGIN { al("a","b"); al("b","a") }'
```

`omarchy-theme-colors` therefore reads only through
`get(k) { return (k in C) ? C[k] : "" }`, which never creates an element. Test
awk changes under both: `apt-get download gawk` and `dpkg -x` it into a temp dir
to get noble's gawk without installing it.

---

## Ghostty themes were named, not rendered

Palettes used to carry `GHOSTTY_THEME="<built-in name>"`, the nearest of
Ghostty's bundled themes. "Nearest" was loose: ethereal and lumon both mapped
to Nord, and vantablack, solitude and matte-black all fell back to
"Builtin Dark". The key is gone. `omarchy-theme-set` now renders
`~/.config/ghostty/themes/omarchy-ubuntu` from Omarchy's own `colors.toml`, so
nothing depends on a theme name that Ghostty may rename between releases (1.2
did).

---

## `debug:disable_logs` and the watchdog

Two deliberate settings that you may want to change once your session is stable:

* `debug { disable_logs = false }` in `hyprland.conf`. Hyprland disables file
  logging by default, which leaves the instance log empty after a crash — useless
  for a new install. Flip it back to `true` later.
* The launcher calls `/opt/hypr/bin/Hyprland` directly, not
  `start-hyprland` (its watchdog wrapper), which makes Hyprland warn at startup.
  This is intentional: a watchdog that auto-restarts turns a *failing* session
  into a **login loop**. Once the session is known-good, switch to
  `exec /opt/hypr/bin/start-hyprland -- "$@"` to get crash recovery.
