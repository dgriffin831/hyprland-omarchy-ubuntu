#!/usr/bin/env bash
# Install all APT build/runtime dependencies for Hyprland 0.56.x on Ubuntu 24.04 (noble).
# Idempotent: safe to re-run.
#
# Nothing here is a PPA and nothing replaces a core runtime -- these are all
# plain noble packages. The pieces noble is too old for are built into /opt by
# the later stages (see scripts/lib.sh for the isolation design).
set -euo pipefail

if ! grep -q 'VERSION_CODENAME=noble' /etc/os-release 2>/dev/null; then
  echo "[warn] this was written for Ubuntu 24.04 (noble); package names may differ here" >&2
fi
if [[ "$(uname -m)" != x86_64 ]]; then
  echo "[FAIL] only x86_64 is supported (found $(uname -m))" >&2
  exit 1
fi

echo "==> Refreshing the package index"
sudo apt-get update

echo "==> Installing build toolchain"
sudo apt-get install -y --no-install-recommends \
  build-essential gcc-14 g++-14 ninja-build meson pkg-config git jq curl ca-certificates \
  python3-pip python3-venv scdoc xz-utils unzip fontconfig

echo "==> Installing Wayland stack"
sudo apt-get install -y --no-install-recommends \
  libwayland-dev libwayland-egl-backend-dev wayland-protocols libwayland-bin

echo "==> Installing XCB / Xwayland stack"
sudo apt-get install -y --no-install-recommends \
  xwayland libxcb1-dev libxcb-composite0-dev libxcb-ewmh-dev libxcb-icccm4-dev \
  libxcb-image0-dev libxcb-render-util0-dev libxcb-res0-dev libxcb-xfixes0-dev \
  libxcb-xinput-dev libxcb-util-dev libxcb-dri3-dev libxcb-present-dev libxcb-shm0-dev \
  libxcb-randr0-dev libxcb-glx0-dev libxcb-keysyms1-dev libxcb-xkb-dev \
  libx11-dev libxext-dev libxfixes-dev libxrender-dev libxcursor-dev \
  libxkbcommon-dev libxkbcommon-x11-dev

echo "==> Installing graphics / render libs"
sudo apt-get install -y --no-install-recommends \
  libdrm-dev libgbm-dev libegl1-mesa-dev libgles2-mesa-dev libgl1-mesa-dev libglvnd-dev \
  libpixman-1-dev libcairo2-dev libpango1.0-dev libjpeg-dev libwebp-dev libspng-dev \
  libmagic-dev libfreetype-dev liblcms2-dev libzip-dev

echo "==> Installing seat / input / system libs"
sudo apt-get install -y --no-install-recommends \
  libseat-dev libinput-dev libudev-dev libliftoff-dev libsystemd-dev libdbus-1-dev \
  libpam0g-dev libtomlplusplus-dev libpugixml-dev hwdata

echo "==> Installing Hyprland 0.56 specific deps (libei/re2/muparser/glslang)"
sudo apt-get install -y --no-install-recommends \
  libeis-dev libre2-dev libmuparser-dev uuid-dev glslang-dev glslang-tools \
  libxcursor-dev libgio-cil-dev 2>/dev/null || \
sudo apt-get install -y --no-install-recommends \
  libeis-dev libre2-dev libmuparser-dev uuid-dev glslang-dev glslang-tools libxcursor-dev

echo "==> Installing source-build deps for wayland / xkbcommon / libinput / lua"
sudo apt-get install -y --no-install-recommends \
  libffi-dev libexpat1-dev libxml2-dev docbook-xsl xsltproc \
  bison flex xkb-data libxcb-xkb-dev \
  libevdev-dev libmtdev-dev libwacom-dev python3-pyudev \
  libreadline-dev libncurses-dev

echo "==> Installing Waybar build deps"
sudo apt-get install -y --no-install-recommends \
  libgtkmm-3.0-dev libgtk-3-dev libjsoncpp-dev libfmt-dev libspdlog-dev \
  libnl-3-dev libnl-genl-3-dev libmpdclient-dev libsigc++-2.0-dev \
  libpulse-dev libplayerctl-dev libupower-glib-dev libgirepository1.0-dev \
  libxkbregistry-dev libdbusmenu-gtk3-dev libevdev-dev

echo "==> Installing desktop runtime (bar/launcher/notify/media/portals)"
# zenity backs the hyprland-dialog shim (hyprland-qtutils needs Qt6 >= 6.5 and
# noble ships 6.4.2, so the real binary cannot be built here).
# alacritty is the guaranteed terminal: 05-install.sh prefers ghostty/kitty/etc.
# if you have one, and falls back to alacritty so Super+Return always works.
sudo apt-get install -y --no-install-recommends \
  mako-notifier wofi fuzzel grim slurp cliphist wl-clipboard brightnessctl playerctl \
  pipewire pipewire-pulse wireplumber libspa-0.2-bluetooth \
  xdg-desktop-portal xdg-desktop-portal-gtk xdg-desktop-portal-wlr \
  network-manager-gnome blueman pavucontrol btop mpv imv \
  fonts-jetbrains-mono fonts-noto-color-emoji papirus-icon-theme \
  libnotify-bin socat polkit-kde-agent-1 qt6-wayland zenity \
  alacritty nautilus gnome-themes-extra \
  wf-recorder gnome-calculator imagemagick unicode-data gnome-keyring unzip

echo "==> APT dependencies installed"
