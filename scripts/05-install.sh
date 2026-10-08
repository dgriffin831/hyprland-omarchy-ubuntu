#!/usr/bin/env bash
# Stage 5: install the Omarchy-style configuration, the session entry, and wire
# up portals. Everything machine-specific is DETECTED here rather than baked
# into a checked-in file -- see scripts/lib-detect.sh.
#
# Backs up anything it replaces so 99-uninstall.sh can undo it.
#
#   ./05-install.sh                       full install, Hyprland becomes default
#   ./05-install.sh --no-default-session  install but leave GNOME as the default
#   ./05-install.sh --regen-apps          re-detect apps.conf (normally preserved)
#   ./05-install.sh --regen-monitors      re-detect monitors.conf (ditto)
set -euo pipefail

HERE="$(dirname "$(readlink -f "$0")")"
REPO="$(dirname "$HERE")"
CONFSRC="$REPO/config"
PREFIX=/opt/hypr
CONF="${XDG_CONFIG_HOME:-$HOME/.config}"
SHARE="$HOME/.local/share/omarchy-ubuntu"
BACKUP="$HOME/.local/share/omarchy-ubuntu-backup"

SET_DEFAULT_SESSION=true
REGEN_APPS=false
REGEN_MONITORS=false
for arg in "$@"; do
  case "$arg" in
    --no-default-session) SET_DEFAULT_SESSION=false ;;
    --regen-apps)         REGEN_APPS=true ;;
    --regen-monitors)     REGEN_MONITORS=true ;;
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$(readlink -f "$0")"
      exit 0 ;;
    *) echo "05-install.sh: unknown option '$arg'" >&2; exit 2 ;;
  esac
done

# shellcheck source=lib-detect.sh
source "$HERE/lib-detect.sh"

log()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[warn] %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31m[FAIL] %s\033[0m\n' "$*" >&2; exit 1; }

[[ -x "$PREFIX/bin/Hyprland" ]] || die "$PREFIX/bin/Hyprland is missing - run stages 01..04 first"

mkdir -p "$SHARE" "$BACKUP" "$CONF"

# ------------------------------------------------------------------ Nerd Font
# The bar and menus use Nerd Font glyphs; Ubuntu's fonts-jetbrains-mono is the
# unpatched upstream font and has none of them.
if ! fc-list 2>/dev/null | grep -qi 'JetBrainsMono Nerd Font'; then
  log "installing JetBrainsMono Nerd Font"
  mkdir -p "$HOME/.local/share/fonts"
  tmp=$(mktemp -d)
  if curl -fsSL -o "$tmp/JetBrainsMono.zip" \
      https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip; then
    unzip -qo "$tmp/JetBrainsMono.zip" -d "$HOME/.local/share/fonts/JetBrainsMonoNerd" \
      -x '*.txt' '*.md' || true
    fc-cache -f >/dev/null
    echo "  installed $(fc-list | grep -ci 'JetBrainsMono Nerd') font faces"
  else
    warn "could not download Nerd Font; bar glyphs will show as boxes"
  fi
  rm -rf "$tmp"
else
  log "JetBrainsMono Nerd Font already installed"
fi

# ------------------------------------------------- helper scripts and themes
log "installing omarchy helper commands to $SHARE"
rm -rf "${SHARE:?}/bin" "${SHARE:?}/themes" "${SHARE:?}/templates"
cp -r "$CONFSRC/bin" "$SHARE/bin"
cp -r "$CONFSRC/themes" "$SHARE/themes"
chmod +x "$SHARE/bin/"*

# omarchy-app re-uses the installer's detection library as its runtime fallback,
# so a browser installed after setup works without re-running anything.
cp "$HERE/lib-detect.sh" "$SHARE/lib-detect.sh"

# wofi's stylesheet is generated (colours inlined) rather than imported -- see
# the note in omarchy-theme-set. Ship the template it builds from.
mkdir -p "$SHARE/templates"
cp "$CONFSRC/wofi/style.css.in" "$SHARE/templates/wofi-style.css.in"

# hyprland-dialog must live on PATH, not in the helper dir: Hyprland looks it up
# by name for its ANR ("application not responding") prompts. It normally comes
# from hyprland-qtutils, which needs Qt6 >= 6.5 while noble ships 6.4.2, so we
# install a zenity-backed shim implementing the same CLI contract.
sudo install -m755 "$CONFSRC/bin/hyprland-dialog" /usr/local/bin/hyprland-dialog
rm -f "$SHARE/bin/hyprland-dialog"

# --------------------------------------------------------------- app detection
# One detection pass feeds two consumers:
#   ~/.config/hypr/apps.conf  hyprlang $terminal/$browser/... used by bindings
#   $SHARE/apps.env           the same values for omarchy-app (waybar, menu)
# Roles with nothing installed point at `omarchy-app <role>`, which explains what
# to install instead of the keybinding silently doing nothing.
log "detecting applications"

# Order matters only for readability; the hyprlang variable name for each role is
# in ROLE_VARS (hyprlang has no naming convention, but the existing configs use
# camelCase, so browser_private -> $browserPrivate).
ROLES=(terminal browser browser_private filemanager editor activity
       messenger music passwords calculator)
declare -A ROLE_VARS=(
  [terminal]=terminal   [browser]=browser        [browser_private]=browserPrivate
  [filemanager]=fileManager [editor]=editor      [activity]=activity
  [messenger]=messenger [music]=music            [passwords]=passwords
  [calculator]=calculator
)
declare -A APP=()

TERM_BIN="$(detect_terminal)"
APP[terminal]="$TERM_BIN"
APP[browser]="$(detect_browser || true)"
APP[browser_private]="$(browser_private "${APP[browser]:--}")"
APP[filemanager]="$(detect_filemanager || true)"
APP[messenger]="$(detect_messenger || true)"
APP[music]="$(detect_music || true)"
APP[passwords]="$(detect_passwords || true)"
APP[calculator]="$(detect_calculator || true)"

# $editor and $activity run a TUI inside the terminal, so they depend on WHICH
# terminal was found -- they all spell "run this command" differently, and
# "$activity" additionally needs class=Activity for the float/centre windowrule.
# See term_cmd in lib-detect.sh.
if   have nvim; then APP[editor]="$(term_cmd "$TERM_BIN" - nvim)"
elif have vim;  then APP[editor]="$(term_cmd "$TERM_BIN" - vim)"
elif have gnome-text-editor; then APP[editor]="gnome-text-editor"
fi

if   have btop; then APP[activity]="$(term_cmd "$TERM_BIN" Activity btop)"
elif have htop; then APP[activity]="$(term_cmd "$TERM_BIN" Activity htop)"
fi

for role in "${ROLES[@]}"; do
  printf '  %-16s %s\n' "$role" "${APP[$role]:-(none found)}"
done

# apps.env: sourced by omarchy-app. Values are full shell command lines, %q-quoted
# so a path with a space cannot break the file.
{
  echo "# Generated by 05-install.sh on $(date -Is) - re-run with --regen-apps."
  echo "# Consumed by omarchy-app; kept in sync with ~/.config/hypr/apps.conf."
  for role in "${ROLES[@]}"; do
    printf 'APP_%s=%q\n' "${role^^}" "${APP[$role]:-}"
  done
} > "$SHARE/apps.env"

# apps.conf: the hyprlang half. Preserved across re-runs because it is the
# natural place to change your default apps.
write_apps_conf() {
  local dst="$1" role
  # The tilde below is deliberate and must NOT be expanded here: the value is
  # written into a hyprlang config where ~ is expanded at exec time, and an
  # absolute /home/<user> path would be wrong if the file were ever copied.
  # shellcheck disable=SC2088
  local omarchy='~/.local/share/omarchy-ubuntu/bin'
  {
    cat <<'HDR'
# Default applications, detected by scripts/05-install.sh at install time.
#
# THIS FILE IS YOURS TO EDIT. The installer generates it once and then leaves it
# alone; pass --regen-apps to have it re-detect.
#
# hyprlang expands variables at parse time, so this file is sourced FIRST from
# hyprland.conf -- before bindings.conf and looknfeel.conf reference them. For
# the same reason these cannot be overridden from local.conf; edit them here.
HDR
    echo
    for role in "${ROLES[@]}"; do
      if [[ -n "${APP[$role]:-}" ]]; then
        printf '$%-15s = %s\n' "${ROLE_VARS[$role]}" "${APP[$role]}"
      else
        printf '$%-15s = %s/omarchy-app %s\n' "${ROLE_VARS[$role]}" "$omarchy" "$role"
      fi
    done
  } > "$dst"
}

# --------------------------------------------------------------- monitor setup
# The checked-in monitors.conf is deliberately generic. Nothing here can know
# your connector names, so we write the auto-detect fallback plus a commented
# example of pinning, and never touch the file again.
write_monitors_conf() {
  local dst="$1"
  {
    cat <<'HDR'
# Monitor layout.
#
# THIS FILE IS YOURS TO EDIT. The installer generates it once and then leaves it
# alone; pass --regen-monitors to reset it.
#
# The catch-all below lights up every output at its preferred mode, which is
# right for a fresh install. To pin a specific output, list it BEFORE the
# catch-all (first matching rule wins):
#
#   monitor = DP-5, highrr, 0x0, 1          # highest refresh rate the panel has
#   monitor = eDP-1, 2880x1800@120, 0x0, 1.5
#   monitor = HDMI-A-1, disable
#
# `hyprctl monitors` (inside the session) lists the real connector names.
HDR
    echo
    echo 'monitor = , preferred, auto, 1'
    echo
    if [[ -d /sys/class/drm ]]; then
      echo '# Connected outputs seen at install time:'
      local c status name
      for c in /sys/class/drm/card[0-9]*-*/status; do
        [[ -r "$c" ]] || continue
        status="$(<"$c")"
        [[ "$status" == connected ]] || continue
        name="${c%/status}"; name="${name##*/}"; name="${name#card*-}"
        printf '#   %-12s %s\n' "$name" "$(head -1 "${c%/status}/modes" 2>/dev/null || echo '?')"
      done
    fi
  } > "$dst"
}

# ----------------------------------------------------------------- dotfiles
# Backups are stored under a flattened name plus a manifest recording the real
# path. The manifest matters: reconstructing "/home/jo_smith/.config/hypr" by
# turning every underscore back into a slash would produce
# "/home/jo/smith/.config/hypr", so 99-uninstall.sh reads the manifest instead
# of guessing.
MANIFEST="$BACKUP/manifest.tsv"

backup_and_install() {
  local src="$1" dst="$2"
  if [[ -e "$dst" && ! -L "$dst" ]]; then
    local safe="${dst//\//_}"
    if [[ ! -e "$BACKUP/$safe" ]]; then
      cp -r "$dst" "$BACKUP/$safe"
      printf '%s\t%s\n' "$safe" "$dst" >> "$MANIFEST"
      echo "  backed up $dst -> $BACKUP/$safe"
    fi
  fi
  mkdir -p "$(dirname "$dst")"
  rm -rf "$dst"
  cp -r "$src" "$dst"
}

# User-owned files inside the managed ~/.config/hypr directory. Rescued across
# the wholesale directory replacement below.
log "installing configs"
KEEP_DIR=$(mktemp -d)
for f in apps.conf monitors.conf local.conf; do
  [[ -f "$CONF/hypr/$f" ]] && cp "$CONF/hypr/$f" "$KEEP_DIR/$f"
done

backup_and_install "$CONFSRC/hypr"   "$CONF/hypr"
backup_and_install "$CONFSRC/waybar" "$CONF/waybar"
backup_and_install "$CONFSRC/wofi"   "$CONF/wofi"
# The template belongs in $SHARE, not in the live config dir; wofi's actual
# style.css is generated by omarchy-theme-set at the end of this script.
rm -f "$CONF/wofi/style.css.in"
backup_and_install "$CONFSRC/mako"   "$CONF/mako"

# wofi launches Terminal=true .desktop entries in its `term`; point it at the
# terminal we detected instead of the one the repo happens to ship as default.
sed -i "s|^term=.*|term=$TERM_BIN|" "$CONF/wofi/config"

if [[ -f "$KEEP_DIR/apps.conf" ]] && ! $REGEN_APPS; then
  cp "$KEEP_DIR/apps.conf" "$CONF/hypr/apps.conf"
  echo "  kept your existing apps.conf (--regen-apps to re-detect)"
else
  write_apps_conf "$CONF/hypr/apps.conf"
  echo "  wrote apps.conf"
fi

if [[ -f "$KEEP_DIR/monitors.conf" ]] && ! $REGEN_MONITORS; then
  cp "$KEEP_DIR/monitors.conf" "$CONF/hypr/monitors.conf"
  echo "  kept your existing monitors.conf (--regen-monitors to reset)"
else
  write_monitors_conf "$CONF/hypr/monitors.conf"
  echo "  wrote monitors.conf"
fi

# local.conf is sourced last and is never generated with content -- it exists so
# there is always a file to put your own overrides in. hyprlang errors on a
# missing `source =` target, so it must exist.
if [[ -f "$KEEP_DIR/local.conf" ]]; then
  cp "$KEEP_DIR/local.conf" "$CONF/hypr/local.conf"
  echo "  kept your existing local.conf"
else
  cat > "$CONF/hypr/local.conf" <<'EOF'
# Your own overrides. Sourced LAST from hyprland.conf, so anything here beats
# the shipped configuration -- extra binds, windowrules, tweaked look and feel.
#
# Exception: the $app variables in apps.conf are expanded at parse time by the
# files that use them, so overriding them here has no effect. Edit apps.conf.
EOF
  echo "  created local.conf"
fi
rm -rf "$KEEP_DIR"

# ghostty's config is YOURS: omarchy-theme-set only rewrites its `theme =` line.
# Seed a translucent background (90% opaque; Hyprland blurs what shows through)
# only when the file sets no background-opacity of its own, so a re-install
# never overrides a value you chose.
if have ghostty; then
  mkdir -p "$CONF/ghostty"
  touch "$CONF/ghostty/config"
  if ! grep -qE '^[[:space:]]*background-opacity[[:space:]]*=' "$CONF/ghostty/config"; then
    printf 'background-opacity = 0.9\n' >> "$CONF/ghostty/config"
    echo "  ghostty: background-opacity = 0.9"
  fi
fi

# ------------------------------------------------------------- laptop tweaks
# The reference machine is a desktop workstation. These are what a laptop
# additionally needs, applied only when the hardware is actually present.
#
# Appending is safe and exactly idempotent: the files above were just replaced
# wholesale from config/, so each run starts from the pristine copy.
if has_battery; then
  log "internal battery detected - enabling laptop behaviour"

  # waybar: the module is fully defined in config.jsonc but commented out of
  # modules-right, because on a desktop it would render an empty slot.
  sed -i 's|//"battery",|"battery",|' "$CONF/waybar/config.jsonc"
  echo "  waybar: battery module enabled"

  # hypridle: a desktop only locks and blanks; a laptop should also suspend.
  cat >> "$CONF/hypr/hypridle.conf" <<'EOF'

# --- added by 05-install.sh because this machine has a battery ---------------
listener {
    timeout = 1800
    on-timeout = systemctl suspend
}
EOF
  echo "  hypridle: suspend after 30 min of idle"
else
  echo "  no internal battery - keeping desktop idle behaviour (lock + blank, no suspend)"
fi

if has_touchpad; then
  log "touchpad detected - enabling workspace swipe"
  cat >> "$CONF/hypr/input.conf" <<'EOF'

# --- added by 05-install.sh because this machine has a touchpad --------------
# Hyprland 0.5x replaced the `gestures {}` block with per-gesture declarations:
#   gesture = <fingers>, <direction>, <action>
gesture = 3, horizontal, workspace
EOF
  echo "  input.conf: 3-finger horizontal workspace swipe"
fi

# ------------------------------------------------------------------- portals
# Screen sharing backend: xdg-desktop-portal-wlr, NOT -hyprland.
#
# xdg-desktop-portal-hyprland >= 1.3.4 requires libpipewire-0.3 >= 1.1.82 and
# noble ships 1.0.5. Building a newer PipeWire client against the system's 1.0.5
# daemon would break at runtime, so we use xdpw instead: Hyprland implements
# zwlr_screencopy_manager_v1, and xdpw + PipeWire both come from the repos, so
# they are version-consistent. Trade-off: xdpw captures whole outputs, so a
# screen share offers monitors rather than a per-window picker.
log "configuring xdg-desktop-portal (wlr backend)"
mkdir -p "$CONF/xdg-desktop-portal" "$CONF/xdg-desktop-portal-wlr"
cat > "$CONF/xdg-desktop-portal/hyprland-portals.conf" <<'EOF'
[preferred]
default=wlr;gtk
org.freedesktop.impl.portal.FileChooser=gtk
org.freedesktop.impl.portal.Settings=gtk
org.freedesktop.impl.portal.Secret=gnome-keyring
org.freedesktop.impl.portal.ScreenCast=wlr
org.freedesktop.impl.portal.Screenshot=wlr
EOF

cat > "$CONF/xdg-desktop-portal-wlr/config" <<'EOF'
[screencast]
output_name=
max_fps=60
chooser_type=simple
chooser_cmd=slurp -f %o -or
EOF

# xdg-desktop-portal (in /usr) only scans /usr/share for backends, so expose
# our prefix-installed hyprland backend there.
if [[ -d $PREFIX/share/xdg-desktop-portal/portals ]]; then
  sudo mkdir -p /usr/share/xdg-desktop-portal/portals
  for p in "$PREFIX"/share/xdg-desktop-portal/portals/*.portal; do
    [[ -e "$p" ]] || continue
    sudo ln -sf "$p" "/usr/share/xdg-desktop-portal/portals/$(basename "$p")"
    echo "  linked $(basename "$p")"
  done
fi
if [[ -d "$PREFIX/share/dbus-1/services" ]]; then
  sudo mkdir -p /usr/share/dbus-1/services
  for s in "$PREFIX"/share/dbus-1/services/*.service; do
    [[ -e "$s" ]] || continue
    sudo ln -sf "$s" "/usr/share/dbus-1/services/$(basename "$s")"
    echo "  linked $(basename "$s")"
  done
fi

# ------------------------------------------------------------ session launcher
# GPU selection and vendor env vars are decided at RUNTIME by this script, not
# generated here, so swapping a card or installing the NVIDIA driver later does
# not require re-running the installer.
log "installing session launcher"
sudo install -m755 "$CONFSRC/session/hyprland-session" /usr/local/bin/hyprland-session

sudo mkdir -p /usr/share/wayland-sessions
sudo tee /usr/share/wayland-sessions/hyprland.desktop >/dev/null <<'EOF'
[Desktop Entry]
Name=Hyprland
Comment=Omarchy-style Hyprland session
Exec=/usr/local/bin/hyprland-session
Type=Application
DesktopNames=Hyprland
Keywords=tiling;wayland;compositor;
EOF

# ------------------------------------------------------------- default session
# GDM reads the per-user default from AccountsService. Keep a backup so the
# uninstaller can put GNOME back.
#
# NOTE: /var/lib/AccountsService/users is mode 0700 root:root, so EVERY test and
# read here must go through sudo. A plain `[[ -f $acct ]]` silently reports
# "missing" for a non-root user, which would clobber the existing record
# (losing keys like Icon= and [InputSource0]) instead of editing it.
if $SET_DEFAULT_SESSION; then
  log "making Hyprland the default session"
  acct=/var/lib/AccountsService/users/$USER
  if sudo test -f "$acct"; then
    sudo cp -n "$acct" "$acct.omarchy-backup"
    sudo cp "$acct" "$BACKUP/accountsservice-$USER"
    sudo chown "$USER" "$BACKUP/accountsservice-$USER"
    if sudo grep -q '^Session=' "$acct"; then
      sudo sed -i 's/^Session=.*/Session=hyprland/' "$acct"
    else
      sudo sed -i '/^\[User\]/a Session=hyprland' "$acct"
    fi
  else
    sudo mkdir -p /var/lib/AccountsService/users
    sudo tee "$acct" >/dev/null <<EOF
[User]
Session=hyprland
SystemAccount=false
EOF
    sudo chmod 600 "$acct"
  fi
  echo "  $(sudo grep '^Session=' "$acct")"
else
  log "leaving the default session alone (--no-default-session)"
  echo "  pick Hyprland from the gear/session list at the login screen"
fi

# --------------------------------------------------------------- wallpapers
# Omarchy's per-theme wallpapers and preview images, at the commit pinned in
# config/themes/omarchy.ref. ~60 MB, skipped when that commit is already here.
# Not fatal: without them every theme falls back to its generated gradient.
log "fetching Omarchy theme wallpapers"
"$SHARE/bin/omarchy-theme-bg-fetch" ||
  warn "could not fetch Omarchy wallpapers; themes use generated gradients until omarchy-theme-bg-fetch succeeds"

# ------------------------------------------------------------------- theme
# A re-install keeps the theme you picked; a first install gets tokyo-night.
theme=$(cat "${XDG_STATE_HOME:-$HOME/.local/state}/omarchy-ubuntu/theme" 2>/dev/null || true)
[[ -n "$theme" && -r "$SHARE/themes/$theme.env" ]] || theme=tokyo-night
log "applying theme ($theme)"
"$SHARE/bin/omarchy-theme-set" "$theme"

# ------------------------------------------------------------------ verify
# Hyprland can validate a config without a seat, which is the only part of the
# install that can be checked without logging in.
log "verifying the configuration"
if out=$("$PREFIX/bin/Hyprland" --verify-config 2>&1); then
  if grep -qiE 'error|invalid|unknown' <<<"$out"; then
    printf '%s\n' "$out" >&2
    die "Hyprland reported config errors (see above)"
  fi
  echo "  $PREFIX/bin/Hyprland --verify-config: clean"
else
  printf '%s\n' "$out" >&2
  die "Hyprland --verify-config failed"
fi

log "Stage 5 complete"
echo "  GNOME remains available: pick it from the gear/session list at the GDM login screen."
echo "  Roll everything back with: $REPO/scripts/99-uninstall.sh"
