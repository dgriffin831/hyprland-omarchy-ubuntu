#!/usr/bin/env bash
# Stage 1c: pin the two build tools Ubuntu 24.04 ships too old, outside APT.
#
#   tool    required by                        noble ships  we install
#   ------  ---------------------------------  -----------  --------------------
#   cmake   Hyprland 0.56 (>= 3.30)            3.28.3       3.31.12 /opt/cmake
#   meson   libxkbcommon 1.13 (>= 1.4), Waybar 1.3.2        1.12.0  /opt/meson-venv
#
# Both are build-time only: nothing in the finished desktop links against them,
# and neither replaces the APT copies -- lib.sh simply puts them first on PATH.
# `sudo rm -rf /opt/cmake /opt/meson-venv` fully reverts this stage.
#
# CMake ships an official static x86_64 tarball, so there is nothing to compile.
# Meson is a Python package; a venv keeps it out of the system site-packages
# (Ubuntu 24.04 marks that externally-managed, PEP 668).

set -euo pipefail

CMAKE_VER="${CMAKE_VER:-3.31.12}"
MESON_VER="${MESON_VER:-1.12.0}"
CMAKE_PREFIX_DIR=/opt/cmake
MESON_VENV=/opt/meson-venv

log()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m[FAIL] %s\033[0m\n' "$*" >&2; exit 1; }

[[ "$(uname -m)" == x86_64 ]] || die "only x86_64 is supported (found $(uname -m))"

# ------------------------------------------------------------------- cmake
if [[ -x "$CMAKE_PREFIX_DIR/bin/cmake" ]] &&
   "$CMAKE_PREFIX_DIR/bin/cmake" --version | head -1 | grep -qF "$CMAKE_VER"; then
  log "cmake $CMAKE_VER already installed in $CMAKE_PREFIX_DIR"
else
  log "installing cmake $CMAKE_VER to $CMAKE_PREFIX_DIR"
  tarball="cmake-$CMAKE_VER-linux-x86_64.tar.gz"
  url="https://github.com/Kitware/CMake/releases/download/v$CMAKE_VER/$tarball"
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  curl -fsSL -o "$tmp/$tarball" "$url" || die "download failed: $url"
  tar -xzf "$tmp/$tarball" -C "$tmp"
  sudo rm -rf "$CMAKE_PREFIX_DIR"
  sudo mkdir -p "$CMAKE_PREFIX_DIR"
  # The tarball has a single cmake-<ver>-linux-x86_64/ top level directory.
  sudo cp -a "$tmp/cmake-$CMAKE_VER-linux-x86_64/." "$CMAKE_PREFIX_DIR/"
  rm -rf "$tmp"
  trap - EXIT
fi

# ------------------------------------------------------------------- meson
if [[ -x "$MESON_VENV/bin/meson" ]] &&
   [[ "$("$MESON_VENV/bin/meson" --version)" == "$MESON_VER" ]]; then
  log "meson $MESON_VER already installed in $MESON_VENV"
else
  log "installing meson $MESON_VER to $MESON_VENV"
  sudo apt-get install -y --no-install-recommends python3-venv python3-pip >/dev/null
  sudo rm -rf "$MESON_VENV"
  sudo python3 -m venv "$MESON_VENV" || die "could not create $MESON_VENV"
  # ninja stays the APT one (noble's 1.11 is new enough); we only need meson.
  sudo "$MESON_VENV/bin/pip" install --quiet --upgrade pip
  sudo "$MESON_VENV/bin/pip" install --quiet "meson==$MESON_VER" \
    || die "pip install meson==$MESON_VER failed"
fi

log "Stage 1c results"
printf '  %-8s %s\n' cmake "$("$CMAKE_PREFIX_DIR/bin/cmake" --version | head -1)"
printf '  %-8s %s\n' meson "$("$MESON_VENV/bin/meson" --version)"
printf '  %-8s %s\n' ninja "$(ninja --version 2>/dev/null || echo 'MISSING - run 01-deps.sh')"
