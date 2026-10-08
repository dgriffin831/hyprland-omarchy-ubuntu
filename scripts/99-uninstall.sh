#!/usr/bin/env bash
# Roll back the Hyprland/Omarchy setup.
#
#   ./99-uninstall.sh          restore the previous default session, remove the
#                              session entry, configs and helper commands
#   ./99-uninstall.sh --full   also delete /opt/hypr, /opt/gcc15, /opt/gcc16,
#                              /opt/cmake, /opt/meson-venv and the Waybar build
#
# The system's own libinput/libxkbcommon/libwayland/libstdc++ were never touched,
# so nothing here can affect the GNOME session.
set -euo pipefail

FULL=false
case "${1:-}" in
  --full) FULL=true ;;
  -h|--help) awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$(readlink -f "$0")"; exit 0 ;;
  '') ;;
  *) echo "99-uninstall.sh: unknown option '$1'" >&2; exit 2 ;;
esac

CONF="${XDG_CONFIG_HOME:-$HOME/.config}"
SHARE="$HOME/.local/share/omarchy-ubuntu"
BACKUP="$HOME/.local/share/omarchy-ubuntu-backup"
SRC="${SRC:-$HOME/dev/hyprland-build}"

log()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[warn] %s\033[0m\n' "$*" >&2; }

if [[ "${XDG_CURRENT_DESKTOP:-}" == Hyprland ]]; then
  warn "you are running inside the Hyprland session you are about to remove;"
  warn "it will keep working until you log out, but log into GNOME afterwards."
fi

log "restoring the default session"
# /var/lib/AccountsService/users is 0700 root:root - every test/read needs sudo.
acct=/var/lib/AccountsService/users/$USER
if sudo test -f "$acct.omarchy-backup"; then
  sudo cp "$acct.omarchy-backup" "$acct"
  sudo rm -f "$acct.omarchy-backup"
  echo "  restored: $(sudo grep '^Session=' "$acct" || echo '(no Session key)')"
elif sudo test -f "$acct"; then
  sudo sed -i 's/^Session=.*/Session=ubuntu/' "$acct"
  echo "  set Session=ubuntu"
fi

log "removing the Hyprland session entry"
sudo rm -f /usr/share/wayland-sessions/hyprland.desktop
sudo rm -f /usr/local/bin/hyprland-session
sudo rm -f /usr/local/bin/hyprland-dialog

log "removing portal links"
for f in /usr/share/xdg-desktop-portal/portals/*.portal \
         /usr/share/dbus-1/services/*.service; do
  [[ -L "$f" ]] || continue
  target=$(readlink -f "$f" 2>/dev/null || true)
  if [[ "$target" == /opt/hypr/* ]]; then
    sudo rm -f "$f"
    echo "  removed $(basename "$f")"
  fi
done
rm -f "$CONF/xdg-desktop-portal/hyprland-portals.conf"
rm -f "$CONF/xdg-desktop-portal-wlr/config"

log "removing installed configuration"
for d in hypr waybar wofi mako; do
  rm -rf "${CONF:?}/$d"
done
# $SHARE includes the fetched Omarchy wallpapers; the cache holds menu thumbnails.
rm -rf "$SHARE" "${XDG_CACHE_HOME:-$HOME/.cache}/omarchy-ubuntu"
# ~/.config/omarchy-ubuntu/backgrounds/ holds YOUR images: keep it, remove only
# the generated wallpaper (and the directory once nothing else is left).
rm -f "$CONF/omarchy-ubuntu/wallpaper.png"
rmdir "$CONF/omarchy-ubuntu" 2>/dev/null || true
if [[ -d "$CONF/omarchy-ubuntu/backgrounds" ]]; then
  echo "  kept your backgrounds in $CONF/omarchy-ubuntu/backgrounds"
fi
rm -rf "${XDG_STATE_HOME:-$HOME/.local/state}/omarchy-ubuntu"
rm -rf "${XDG_STATE_HOME:-$HOME/.local/state}/hyprland"

# ------------------------------------------------------------------- restore
# 05-install.sh records every backup in manifest.tsv as "<flatname>\t<realpath>".
# Do NOT reconstruct the path by replacing underscores with slashes: a home
# directory like /home/jo_smith would be rebuilt as /home/jo/smith.
if [[ -f "$BACKUP/manifest.tsv" ]]; then
  log "restoring your pre-existing configs from $BACKUP"
  while IFS=$'\t' read -r safe dest; do
    [[ -n "$safe" && -n "$dest" ]] || continue
    [[ -e "$BACKUP/$safe" ]] || continue
    case "$dest" in
      "$HOME"/*) ;;                     # only ever restore inside $HOME
      *) warn "skipping suspicious backup target: $dest"; continue ;;
    esac
    mkdir -p "$(dirname "$dest")"
    rm -rf "$dest"
    cp -r "$BACKUP/$safe" "$dest" && echo "  restored $dest"
  done < "$BACKUP/manifest.tsv"
elif compgen -G "$BACKUP/_home_*" >/dev/null; then
  warn "no manifest.tsv (backup predates it); restore by hand from $BACKUP"
  ls -1 "$BACKUP"
fi

if $FULL; then
  log "removing Waybar"
  if [[ -d "$SRC/Waybar/_build" ]] && command -v ninja >/dev/null; then
    if sudo ninja -C "$SRC/Waybar/_build" uninstall >/dev/null 2>&1; then
      echo "  ninja uninstall (clean removal via the build tree)"
    else
      sudo rm -f /usr/local/bin/waybar
      echo "  ninja uninstall failed; removed /usr/local/bin/waybar directly"
    fi
  else
    sudo rm -f /usr/local/bin/waybar
    echo "  removed /usr/local/bin/waybar (build tree gone; a few /usr/local/share"
    echo "  data files from Waybar may remain and are harmless)"
  fi

  log "removing the build prefix and pinned toolchains"
  sudo rm -rf /opt/hypr /opt/gcc15 /opt/gcc16 /opt/cmake /opt/meson-venv
  echo "  removed /opt/{hypr,gcc15,gcc16,cmake,meson-venv}"
  echo "  (source trees remain in $SRC - delete manually if you want the space)"
else
  log "kept /opt/hypr, Waybar and the toolchains (pass --full to remove them)"
fi

log "done"
echo "  Log out and pick your GNOME session at the login screen."
echo "  APT packages installed as build/runtime deps were left in place; they are"
echo "  harmless and shared with other software. Review with: apt list --manual-installed"
