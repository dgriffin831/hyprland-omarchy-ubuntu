#!/usr/bin/env bash
# Stage 3: build the Hyprland ecosystem itself, pinned to the tags that
# satisfy Hyprland 0.56.2's declared minimums.
#
# Note: udis86 and glaze are intentionally NOT built here. Hyprland vendors
# udis86 as a subproject, and requires glaze 7.x (which it FetchContent-pulls),
# so installing glaze 8.x would be rejected by its version range.

source "$(dirname "$(readlink -f "$0")")/lib.sh"

# Qt6 is needed only by xdg-desktop-portal-hyprland's share picker.
log "ensuring Qt6 + misc build deps"
sudo apt-get install -y --no-install-recommends \
  qt6-base-dev qt6-base-private-dev libzip-dev librsvg2-dev libpipewire-0.3-dev \
  libgbm-dev libglslang-dev 2>/dev/null \
  || sudo apt-get install -y --no-install-recommends \
     qt6-base-dev libzip-dev librsvg2-dev libpipewire-0.3-dev

# ------------------------------------------------------- core hypr libraries
fetch hyprland-protocols   https://github.com/hyprwm/hyprland-protocols   v0.7.1
build_cmake hyprland-protocols   # upstream migrated from meson to cmake

fetch hyprwayland-scanner  https://github.com/hyprwm/hyprwayland-scanner  v0.4.6
build_cmake hyprwayland-scanner

fetch hyprutils            https://github.com/hyprwm/hyprutils            v0.14.2
build_cmake hyprutils

fetch hyprwire             https://github.com/hyprwm/hyprwire             v0.3.1
build_cmake hyprwire -DHYPRWIRE_BUILD_TESTS=OFF   # required by hyprctl

fetch hyprlang             https://github.com/hyprwm/hyprlang             v0.6.8
build_cmake hyprlang

fetch hyprcursor           https://github.com/hyprwm/hyprcursor           v0.1.13
build_cmake hyprcursor

fetch hyprgraphics         https://github.com/hyprwm/hyprgraphics         v0.5.1
build_cmake hyprgraphics

fetch aquamarine           https://github.com/hyprwm/aquamarine           v0.15.0
build_cmake aquamarine

# ------------------------------------------------------------ the compositor
fetch Hyprland             https://github.com/hyprwm/Hyprland             v0.56.2
build_cmake Hyprland -DNO_XWAYLAND=OFF

# ------------------------------------------------------------------ the tools
# hyprtoolkit is the shared UI library newer hyprwm tools (hyprpaper, hyprsunset)
# draw their surfaces with; it must precede them.
# Pinned to v0.5.4: v0.6.0 uses PANGO_WRAP_NONE, which needs pango >= 1.56 and
# noble ships 1.52.1. hyprpaper only requires >= 0.4.1, so 0.5.4 is fine.
fetch hyprtoolkit         https://github.com/hyprwm/hyprtoolkit         v0.5.4
build_cmake hyprtoolkit

fetch hypridle             https://github.com/hyprwm/hypridle           v0.1.8
build_cmake hypridle

fetch hyprlock             https://github.com/hyprwm/hyprlock             v0.9.6
build_cmake hyprlock

fetch hyprpaper            https://github.com/hyprwm/hyprpaper            v0.8.4
build_cmake hyprpaper

fetch hyprsunset           https://github.com/hyprwm/hyprsunset           v0.4.0
build_cmake hyprsunset

fetch xdg-desktop-portal-hyprland https://github.com/hyprwm/xdg-desktop-portal-hyprland v1.4.1
# NOT BUILT. From v1.3.4 xdph requires libpipewire-0.3 >= 1.1.82 and noble ships
# 1.0.5; a newer PipeWire client against the system 1.0.5 daemon fails at
# runtime. 05-install.sh configures xdg-desktop-portal-wlr from the repos
# instead, which works because Hyprland implements zwlr_screencopy_manager_v1.
# Revisit if a newer PipeWire ever lands in noble.
# build_cmake xdg-desktop-portal-hyprland

log "Stage 3 results"
for b in Hyprland hyprctl hypridle hyprlock hyprpaper hyprsunset; do
  if [[ -x "$PREFIX/bin/$b" ]]; then
    printf '  %-14s %s\n' "$b" "OK"
  else
    printf '  %-14s %s\n' "$b" "MISSING"
  fi
done
"$PREFIX/bin/Hyprland" --version 2>&1 | head -3 || true
