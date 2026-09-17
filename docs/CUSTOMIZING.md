# Customizing

Three files under `~/.config/hypr/` are **yours**. `scripts/05-install.sh`
generates each once and then preserves it on every later run, so re-installing or
re-running a stage never clobbers your edits.

| File | Owns |
| --- | --- |
| `apps.conf` | which application each keybind opens |
| `monitors.conf` | resolution, refresh rate, scale, position |
| `local.conf` | everything else — sourced last, so it wins |

Everything else in `~/.config/{hypr,waybar,wofi,mako}` is **managed**: it is
replaced from `config/` on every `05-install.sh` run. Edit it in the repo, not in
place — or override it from `local.conf`.

Reload after any change: `Super`+`Shift`+`R`, or `hyprctl reload`.

---

## Default applications — `apps.conf`

Generated from what is actually installed. On the reference machine:

```ini
$terminal        = ghostty
$browser         = chromium
$browserPrivate  = chromium --incognito
$fileManager     = nautilus --new-window
$editor          = ghostty -e nvim
$activity        = ghostty --class=Activity -e btop
$messenger       = signal-desktop
$music           = spotify
$passwords       = 1password
$calculator      = gnome-calculator
```

Change any line and reload. Two things to know:

* **`local.conf` cannot override these.** hyprlang expands variables at *parse*
  time, and `bindings.conf` is parsed before `local.conf` is sourced. Edit
  `apps.conf` itself.
* **`$activity` needs its class flag.** `windowrules.conf` floats and centres
  `class ^(Activity)$`. Each terminal spells that differently:

  | Terminal | Class flag | Run a command |
  | --- | --- | --- |
  | ghostty | `--class=NAME` | `-e CMD` |
  | alacritty | `--class NAME` | `-e CMD` |
  | kitty | `--class NAME` | `CMD` |
  | wezterm | `start --class NAME --` | `start -- CMD` |
  | foot | `--app-id NAME` | `CMD` |
  | gnome-terminal | *unsupported* | `-- CMD` |

  `term_cmd()` in `scripts/lib-detect.sh` encodes this table; if you add a
  terminal, add it there too so `--regen-apps` keeps working.

Roles with nothing installed point at `omarchy-app <role>`, which pops a
notification naming what to install rather than the bind doing nothing. To
re-detect everything after installing new apps:

```bash
scripts/05-install.sh --regen-apps
```

`omarchy-app` also re-detects live, so a browser installed after setup works
immediately from the bar and menu even before you regenerate.

---

## Monitors — `monitors.conf`

The generated file is just the catch-all, plus a comment listing the outputs the
installer saw:

```ini
monitor = , preferred, auto, 1
```

To pin an output, list it **before** the catch-all — first match wins:

```ini
monitor = DP-5, highrr, 0x0, 1              # highest refresh rate advertised
monitor = eDP-1, 2880x1800@120, 0x0, 1.5    # explicit mode + fractional scale
monitor = HDMI-A-1, 1920x1080, 3440x0, 1    # to the right of a 3440-wide primary
monitor = DP-3, disable
monitor = , preferred, auto, 1
```

`highrr` is worth preferring over a hardcoded fractional refresh rate: it picks
the highest the panel advertises and survives an EDID change.

Get real connector names from inside the session:

```bash
hyprctl monitors | grep -E 'Monitor|availableModes'
```

`scripts/05-install.sh --regen-monitors` resets the file to the generated form.

---

## Anything else — `local.conf`

Sourced last from `hyprland.conf`, so it overrides the shipped configuration:

```ini
# extra binds
bind = SUPER, B, exec, obsidian
bind = SUPER SHIFT, W, exec, ~/bin/pick-wallpaper

# look and feel tweaks
general {
    gaps_out = 4
    border_size = 1
}
decoration:rounding = 8

# per-app rules
windowrule = float true, match:class ^(org\.gnome\.Nautilus)$
windowrule = workspace 3, match:class ^(Slack)$

# a per-device input override
device {
    name = logitech-mx-master-3
    sensitivity = -0.2
}
```

---

## Themes

Seven palettes ship in `config/themes/`. Switch live:

```bash
omarchy-theme-set nord            # or Super+Ctrl+Shift+Space for the picker
```

One switch regenerates Hyprland's `theme.conf`, Waybar's `colors.css`, wofi's
`style.css` (inlined — see [GOTCHAS.md](GOTCHAS.md)), mako's config, hyprlock's
config, ghostty's theme line and the wallpaper, then reloads everything.

**Adding a theme is one file.** Copy any `.env` and change the values:

```ini
NAME="Solarized Dark"
GHOSTTY_THEME="Solarized Dark"      # exact, case-sensitive ghostty theme name
BG=002b36        BG_ALT=073642      SURFACE=094352     BORDER=0f4d5c
FG=eee8d5        FG_DIM=93a1a1      DIM=586e75
ACCENT=268bd2    ACCENT2=6c71c4
OK=859900        WARN=b58900        ERR=dc322f         INFO=2aa198
```

All 14 colours are **bare 6-digit hex, no `#`** — they get interpolated into both
`rgb(xxxxxx)` for hyprlang and `#xxxxxx` for GTK CSS. `tools/verify.sh` checks
that every palette defines every key in the right format.

---

## Keybindings

All 137 binds live in `config/hypr/bindings.conf`, grouped by purpose. The
searchable in-session cheatsheet (`Super`+`K`) reads that file directly and
resolves the `$app` variables, so it is never out of date.

Two shipped choices you may want to change:

* **`Ctrl`+`Left`/`Right` switch workspaces.** This shadows word-wise cursor
  movement in every application — terminals, editors, browser address bars. It is
  Omarchy's default; delete those two lines if you type more than you switch.
* **`Super`+`C`/`X`/`V` are a unified clipboard.** `omarchy-clipboard` inspects
  the focused window's class and forwards `Ctrl`+`Shift`+`C/V` to terminals and
  `Ctrl`+`C/V` to everything else. If you use a terminal not in
  `TERMINAL_CLASSES` there, add its class.

`tools/verify.sh` fails on an accidental duplicate `mods+key`, which otherwise
silently shadows the earlier bind.

---

## Waybar

`config/waybar/config.jsonc` is the layout, `style.css` the styling; colours come
from the generated `colors.css`, so the stylesheet is theme-independent.

The `battery` module is defined but commented out of `modules-right`; the
installer uncomments it when the machine has an internal battery. To force it:

```bash
sed -i 's|//"battery",|"battery",|' ~/.config/waybar/config.jsonc && pkill -SIGUSR2 waybar
```

Everything the bar launches goes through `omarchy-app`, so the bar never names a
specific terminal or browser.

---

## Laptops

The reference machine is a desktop, so three things are applied only when the
hardware is detected:

| Detected | Effect |
| --- | --- |
| internal battery | waybar `battery` module; `systemctl suspend` after 30 min idle |
| touchpad | `gesture = 3, horizontal, workspace` |

`has_battery()` deliberately ignores UPS and USB-C PD supplies
(`ucsi-source-psy-*`, `hid-*`) — they show up as `type: Battery` and would
otherwise make a desktop look like a laptop.

Also worth adding on a laptop, in `local.conf`:

```ini
# dim the keyboard backlight and lock on lid close is handled by systemd-logind,
# but a monitor rule for the internal panel usually helps:
monitor = eDP-1, preferred, auto, 1.25
```

and in `~/.config/hypr/hypridle.conf` (managed — copy to `local.conf` style edits
in the repo if you want them permanent), consider a shorter blank timeout on
battery.
