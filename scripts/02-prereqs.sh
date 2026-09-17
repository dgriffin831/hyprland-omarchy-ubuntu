#!/usr/bin/env bash
# Stage 2: build the base libraries that Ubuntu 24.04 ships too old for
# Hyprland 0.56.x. All land in /opt/hypr (see lib.sh for the isolation design).
#
#   requirement            noble ships    we build
#   ---------------------  -------------  ------------
#   lua >=5.5 <5.6         5.4.6          5.5.1
#   wayland-server 1.22.91 1.22.0         1.26.0
#   wayland-protocols 1.49 1.45           1.49
#   xkbcommon 1.11.0       1.6.0          1.13.2
#   libinput 1.29          1.25.0         1.31.3
#   libdisplay-info 0.2.0  0.1.1          0.2.0
#   sdbus-c++ 2.0.0        1.4.0          2.3.1

source "$(dirname "$(readlink -f "$0")")/lib.sh"

sudo mkdir -p "$PREFIX"/{bin,lib,include,share}

# ---------------------------------------------------------------- Lua 5.5.1
if [[ "$(mod_ver lua5.5)" == ABSENT ]]; then
  log "building lua 5.5.1"
  cd "$SRC" || die "cannot cd to $SRC"
  [[ -f lua-5.5.1.tar.gz ]] || curl -sSL -O https://www.lua.org/ftp/lua-5.5.1.tar.gz
  rm -rf lua-5.5.1 && tar -xzf lua-5.5.1.tar.gz
  cd lua-5.5.1 || die "lua source tree missing after extract"
  make -j"$NPROC" MYCFLAGS="-fPIC -O2" linux-readline >/dev/null 2>&1 \
    || make -j"$NPROC" MYCFLAGS="-fPIC -O2" linux >/dev/null 2>&1 \
    || make -j"$NPROC" MYCFLAGS="-fPIC -O2" all >/dev/null 2>&1 \
    || die "lua build failed"
  sudo make install INSTALL_TOP="$PREFIX" >/dev/null || die "lua install failed"

  # Lua upstream ships no pkg-config file; Hyprland looks for lua5.5.
  luaver=$(sudo "$PREFIX/bin/lua" -v 2>&1 | awk '{print $2}')
  sudo mkdir -p "$PREFIX/lib/pkgconfig"
  sudo tee "$PREFIX/lib/pkgconfig/lua5.5.pc" >/dev/null <<EOF
prefix=$PREFIX
libdir=\${prefix}/lib
includedir=\${prefix}/include
Name: Lua
Description: Lua language engine
Version: ${luaver:-5.5.1}
Libs: -L\${libdir} -llua -lm
Cflags: -I\${includedir}
EOF
else
  log "lua5.5 already present ($(mod_ver lua5.5)) - skipping"
fi

# ------------------------------------------------------------- wayland 1.26
fetch wayland https://gitlab.freedesktop.org/wayland/wayland.git 1.26.0
build_meson wayland -Ddocumentation=false -Dtests=false -Ddtd_validation=false

# --------------------------------------------------- wayland-protocols 1.49
fetch wayland-protocols https://gitlab.freedesktop.org/wayland/wayland-protocols.git 1.49
build_meson wayland-protocols -Dtests=false

# ---------------------------------------------------------- xkbcommon 1.13.2
fetch libxkbcommon https://github.com/xkbcommon/libxkbcommon xkbcommon-1.13.2
build_meson libxkbcommon -Denable-docs=false -Denable-bash-completion=false

# ------------------------------------------------------------ libinput 1.31.3
fetch libinput https://gitlab.freedesktop.org/libinput/libinput.git 1.31.3
build_meson libinput -Ddocumentation=false -Dtests=false -Ddebug-gui=false \
  -Dlibwacom=true -Dinstall-tests=false

# ------------------------------------------------------ libdisplay-info 0.2.0
fetch libdisplay-info https://gitlab.freedesktop.org/emersion/libdisplay-info.git 0.2.0
build_meson libdisplay-info

# ----------------------------------------------------------- sdbus-c++ 2.3.1
fetch sdbus-cpp https://github.com/Kistler-Group/sdbus-cpp v2.3.1
build_cmake sdbus-cpp \
  -DSDBUSCPP_BUILD_CODEGEN=OFF \
  -DSDBUSCPP_BUILD_TESTS=OFF \
  -DSDBUSCPP_BUILD_EXAMPLES=OFF \
  -DSDBUSCPP_BUILD_DOCS=OFF

# ------------------------------------------------------------- libseat 0.9.3
# Needed in the prefix even though noble's 0.8.0 satisfies aquamarine: it is the
# FIRST module in aquamarine's pkg_check_modules() list, so keeping it here is
# what puts /opt/hypr/lib ahead of /usr/lib in CMake's library search order.
# See the AMBIGUOUS_LIBS note in lib.sh.
fetch seatd https://github.com/kennylevinsen/seatd 0.9.3
build_meson seatd -Dserver=disabled -Dman-pages=disabled -Dexamples=disabled \
  -Dlibseat-logind=systemd -Dlibseat-seatd=enabled

# ------------------------------------------------------- xcb-util-errors 1.0.1
# Required by Hyprland for Xwayland support; not packaged in noble at all.
if [[ "$(mod_ver xcb-errors)" == ABSENT ]]; then
  sudo apt-get install -y --no-install-recommends \
    xcb-proto python3-xcbgen autoconf automake libtool xutils-dev >/dev/null
  fetch libxcb-errors https://gitlab.freedesktop.org/xorg/lib/libxcb-errors.git xcb-util-errors-1.0.1
  build_autotools libxcb-errors   # autotools, not meson
else
  log "xcb-errors already present ($(mod_ver xcb-errors)) - skipping"
fi

# --------------------------------------------------------- pkg-config shims
# Ubuntu's libiniparser-dev installs the library and headers but no .pc file,
# while hyprtoolkit requires the `iniparser` pkg-config module. Provide a shim
# that points at the system copy instead of building a duplicate iniparser.
sudo apt-get install -y --no-install-recommends libiniparser-dev libabsl-dev >/dev/null
if [[ ! -f "$PREFIX/lib/pkgconfig/iniparser.pc" ]]; then
  log "adding iniparser.pc shim (Ubuntu ships none)"
  sudo mkdir -p "$PREFIX/lib/pkgconfig"
  sudo tee "$PREFIX/lib/pkgconfig/iniparser.pc" >/dev/null <<'EOF'
prefix=/usr
libdir=${prefix}/lib/x86_64-linux-gnu
includedir=${prefix}/include/iniparser
Name: iniparser
Description: ini file parser (Ubuntu system copy; .pc shim)
Version: 4.1
Libs: -L${libdir} -liniparser
Cflags: -I${includedir}
EOF
fi

log "Stage 2 results"
for m in lua5.5 wayland-server wayland-protocols xkbcommon libinput libdisplay-info sdbus-c++ libseat xcb-errors iniparser; do
  printf '  %-22s %s\n' "$m" "$(mod_ver "$m")"
done
