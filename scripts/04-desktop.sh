#!/usr/bin/env bash
# Stage 4: the desktop pieces around the compositor.
#
#   waybar 0.15.0  - top bar (Omarchy's own bar is a Quickshell process, which
#                    is not portable off Arch; Waybar reproduces the layout)
#   hyprpicker     - colour picker for Super+PrintScreen
#
# IMPORTANT: Waybar is built entirely against SYSTEM libraries, NOT /opt/hypr.
# GTK3 links the system libwayland-client; if Waybar linked our prefix's
# libwayland 1.26 as well, the process would end up with two copies of
# libwayland-client and crash. Wayland is wire-compatible across versions, so a
# system-built Waybar talks to our 1.26 compositor fine.

source "$(dirname "$(readlink -f "$0")")/lib.sh"

# ------------------------------------------------------------------ hyprpicker
# Links hyprutils, so it must use the same compiler/ABI as the rest of the stack.
fetch hyprpicker https://github.com/hyprwm/hyprpicker v0.4.7
build_cmake hyprpicker

# --------------------------------------------------------------------- waybar
log "building waybar 0.15.0 against system libraries"
fetch Waybar https://github.com/Alexays/Waybar 0.15.0

(
  # Deliberately drop the prefix from the build environment.
  unset PKG_CONFIG_PATH CMAKE_PREFIX_PATH LDFLAGS LD_LIBRARY_PATH
  export CC=gcc-14 CXX=g++-14
  export PATH="/opt/meson-venv/bin:/usr/bin:/bin"

  rm -rf "$SRC/Waybar/_build"
  mkdir -p "$SRC/logs"

  # spdlog (needs >=1.15.2, noble has 1.12) and gtk-layer-shell (needs >=0.9.0,
  # noble has 0.8.2) come from meson wraps. wireplumber needs 0.5, noble has
  # 0.4.17, so we use the pulseaudio backend instead (pipewire-pulse provides it).
  run Waybar meson setup "$SRC/Waybar/_build" "$SRC/Waybar" \
    --prefix=/usr/local \
    --buildtype=release \
    --wrap-mode=default \
    -Dwireplumber=disabled \
    -Dpulseaudio=enabled \
    -Dmpris=enabled \
    -Dcava=disabled \
    -Dexperimental=false \
    -Dtests=disabled \
    -Dman-pages=disabled

  run Waybar ninja -C "$SRC/Waybar/_build" -j"$NPROC"
  run Waybar sudo ninja -C "$SRC/Waybar/_build" install
)

log "Stage 4 results"
printf '  %-14s %s\n' waybar     "$(/usr/local/bin/waybar --version 2>/dev/null | head -1 || echo MISSING)"
printf '  %-14s %s\n' hyprpicker "$([[ -x $PREFIX/bin/hyprpicker ]] && echo OK || echo MISSING)"
