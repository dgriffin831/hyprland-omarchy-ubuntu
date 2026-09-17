#!/usr/bin/env bash
# Hardware and application detection, used by 05-install.sh to turn the
# checked-in configuration into something correct for *this* machine.
#
# WHY THIS EXISTS: the configs in config/ were originally written for one
# workstation (NVIDIA dGPU driving the only display, ghostty as the terminal,
# a 3440x1440 ultrawide on DP-5). None of that is true of a vanilla Ubuntu
# install, so everything machine-specific is detected at install time instead
# of being baked into a file somebody has to remember to edit.
#
# Detected here:                       consumed by:
#   terminal / browser / editor / ...  ~/.config/hypr/apps.conf + apps.env
#   battery present                    waybar battery module, hypridle suspend
#   touchpad present                   input.conf gesture line
#
# GPU selection is deliberately NOT here: it happens at runtime inside
# /usr/local/bin/hyprland-session so a GPU swap or a driver install does not
# require re-running the installer. See 05-install.sh.

# ---------------------------------------------------------------- primitives

have() { command -v "$1" >/dev/null 2>&1; }

# first_of <candidate>... : print the first candidate found on PATH.
first_of() {
  local c
  for c in "$@"; do
    have "$c" && { printf '%s' "$c"; return 0; }
  done
  return 1
}

# ---------------------------------------------------------------- terminals
#
# Terminals disagree on how to run a command and how to set the app-id/class,
# and we need both: `$editor` runs nvim inside the terminal, and `$activity`
# needs class=Activity so windowrules.conf can float and centre it.
#
#   terminal        run a command      set class
#   ghostty         -e CMD             --class=NAME
#   alacritty       -e CMD             --class NAME
#   kitty           CMD (positional)   --class NAME
#   wezterm         start -- CMD       start --class NAME -- CMD
#   foot            CMD (positional)   --app-id NAME
#   gnome-terminal  -- CMD             (none)
#
# gnome-terminal cannot set a class, so an Activity window launched from it will
# not match the float/centre rules. It is last-resort only; 01-deps.sh installs
# alacritty precisely so a supported terminal always exists.

TERMINAL_CANDIDATES=(ghostty alacritty kitty wezterm foot gnome-terminal xterm)

detect_terminal() { first_of "${TERMINAL_CANDIDATES[@]}" || printf 'xterm'; }

# term_cmd <terminal> <class|-> <command...> : print a full command line.
term_cmd() {
  local term="$1" class="$2"; shift 2
  local cmd="$*"

  case "$term" in
    ghostty)
      [[ "$class" == - ]] && printf '%s -e %s' "$term" "$cmd" \
                          || printf '%s --class=%s -e %s' "$term" "$class" "$cmd" ;;
    alacritty)
      [[ "$class" == - ]] && printf '%s -e %s' "$term" "$cmd" \
                          || printf '%s --class %s -e %s' "$term" "$class" "$cmd" ;;
    kitty)
      [[ "$class" == - ]] && printf '%s %s' "$term" "$cmd" \
                          || printf '%s --class %s %s' "$term" "$class" "$cmd" ;;
    wezterm)
      [[ "$class" == - ]] && printf '%s start -- %s' "$term" "$cmd" \
                          || printf '%s start --class %s -- %s' "$term" "$class" "$cmd" ;;
    foot)
      [[ "$class" == - ]] && printf '%s %s' "$term" "$cmd" \
                          || printf '%s --app-id %s %s' "$term" "$class" "$cmd" ;;
    gnome-terminal)
      printf '%s -- %s' "$term" "$cmd" ;;   # no class support
    *)
      printf '%s -e %s' "$term" "$cmd" ;;   # xterm and friends
  esac
}

# ---------------------------------------------------------------- browsers

BROWSER_CANDIDATES=(
  chromium chromium-browser google-chrome-stable google-chrome
  brave-browser vivaldi-stable microsoft-edge-stable firefox firefox-esr
)

detect_browser() { first_of "${BROWSER_CANDIDATES[@]}" || true; }

# browser_private <browser> : print the private/incognito invocation.
browser_private() {
  case "$1" in
    firefox|firefox-esr) printf '%s --private-window' "$1" ;;
    ''|-)                printf '' ;;
    *)                   printf '%s --incognito' "$1" ;;   # all Chromium forks
  esac
}

# ---------------------------------------------------------------- other roles

detect_filemanager() {
  local fm
  fm=$(first_of nautilus nemo thunar dolphin pcmanfm caja) || return 0
  case "$fm" in
    nautilus) printf 'nautilus --new-window' ;;
    nemo)     printf 'nemo --new-window' ;;
    *)        printf '%s' "$fm" ;;
  esac
}

detect_messenger() {
  first_of signal-desktop slack discord element-desktop telegram-desktop \
           teams-for-linux || true
}

detect_music() {
  first_of spotify spotify-launcher youtube-music rhythmbox lollypop || true
}

detect_passwords() {
  first_of 1password bitwarden keepassxc-cli keepassxc || true
}

detect_calculator() {
  first_of gnome-calculator galculator kcalc qalculate-gtk || true
}

# ---------------------------------------------------------------- hardware

# has_battery : true on laptops. Ignores UPS/USB-C PD "supplies", which appear
# as ucsi-source-psy-* / hid-* and are NOT the machine's own battery.
has_battery() {
  local bat
  for bat in /sys/class/power_supply/*; do
    [[ -r "$bat/type" ]] || continue
    [[ "$(<"$bat/type")" == Battery ]] || continue
    case "${bat##*/}" in
      ucsi-*|hid-*|*-source-psy-*) continue ;;   # peripheral / PD source
    esac
    return 0
  done
  return 1
}

# has_touchpad : true if libinput sees a touchpad-capable device. Falls back to
# the /sys property when libinput's list-devices is unavailable (it needs the
# input group or root on some systems).
has_touchpad() {
  local d
  for d in /sys/class/input/input*/name; do
    [[ -r "$d" ]] || continue
    grep -qiE 'touchpad|trackpad|synaptics|glidepoint' "$d" && return 0
  done
  # ID_INPUT_TOUCHPAD is what libinput itself keys off.
  if have udevadm; then
    udevadm info --export-db 2>/dev/null | grep -q 'ID_INPUT_TOUCHPAD=1' && return 0
  fi
  return 1
}

# has_nvidia : NVIDIA kernel module loaded (not merely an NVIDIA card present --
# without the driver, the vendor env vars below would break rendering).
has_nvidia() { [[ -e /proc/driver/nvidia/version ]]; }

# gpu_count : number of DRM cards (not connectors).
gpu_count() {
  local n=0 c
  for c in /sys/class/drm/card[0-9]*; do
    [[ -e "$c/dev" ]] || continue
    [[ "${c##*/}" == *-* ]] && continue
    n=$((n + 1))
  done
  printf '%s' "$n"
}

# primary_resolution : "WIDTHxHEIGHT" of the largest connected mode, for
# wallpaper generation. Falls back to 1920x1080 on a headless/odd machine.
primary_resolution() {
  local best_w=0 best_h=0 modes w h
  for modes in /sys/class/drm/card[0-9]*-*/modes; do
    [[ -r "$modes" ]] || continue
    IFS=x read -r w h < <(head -1 "$modes" 2>/dev/null || true)
    [[ "$w" =~ ^[0-9]+$ && "$h" =~ ^[0-9]+$ ]] || continue
    if (( w * h > best_w * best_h )); then best_w=$w; best_h=$h; fi
  done
  if (( best_w > 0 )); then printf '%dx%d' "$best_w" "$best_h"
  else printf '1920x1080'; fi
}
