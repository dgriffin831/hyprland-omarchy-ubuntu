#!/usr/bin/env bash
# Shared build environment for the Hyprland source stack.
#
# DESIGN: everything we build lives in an isolated prefix (/opt/hypr) and is
# linked with an explicit RPATH. We never add /opt/hypr/lib to ld.so.conf, so
# the existing Ubuntu/GNOME desktop keeps using the system libinput,
# libxkbcommon and libwayland. Removing /opt/hypr fully reverts the toolchain.

set -euo pipefail

export PREFIX=/opt/hypr
export SRC="${SRC:-$HOME/dev/hyprland-build}"

# Pinned CMake (>=3.30 required by Hyprland; Ubuntu 24.04 ships 3.28) and a
# pinned Meson (>=1.4 required by libxkbcommon; Ubuntu 24.04 ships 1.3.2).
# Both are build-time only and live outside the system package manager.
export PATH="/opt/cmake/bin:/opt/meson-venv/bin:$PREFIX/bin:$PATH"

# Our prefix must win over system libs at build time.
export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig:$PREFIX/share/pkgconfig:$PREFIX/lib/x86_64-linux-gnu/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
export CMAKE_PREFIX_PATH="$PREFIX${CMAKE_PREFIX_PATH:+:$CMAKE_PREFIX_PATH}"

# Hyprland 0.56 needs libstdc++ 16 (std::ranges::starts_with, P1659R3) and
# hyprwire needs libstdc++ 15 (std::vector::append_range). Ubuntu 24.04 ships
# neither. Our GCC lives in /opt/gcc16 and binaries get an RPATH to its
# runtime, so the system libstdc++6 is never replaced.
if [[ -x /opt/gcc16/bin/g++-16 ]]; then
  export CC=/opt/gcc16/bin/gcc-16
  export CXX=/opt/gcc16/bin/g++-16
  GCC_RPATH="-Wl,-rpath,/opt/gcc16/lib64 -L/opt/gcc16/lib64"
elif [[ -x /opt/gcc15/bin/g++-15 ]]; then
  export CC=/opt/gcc15/bin/gcc-15
  export CXX=/opt/gcc15/bin/g++-15
  GCC_RPATH="-Wl,-rpath,/opt/gcc15/lib64 -L/opt/gcc15/lib64"
else
  export CC=gcc-14
  export CXX=g++-14
  GCC_RPATH=""
fi

# Bake the prefix (and the GCC runtime) into every binary we produce.
export LDFLAGS="-Wl,-rpath,$PREFIX/lib -L$PREFIX/lib $GCC_RPATH${LDFLAGS:+ $LDFLAGS}"
export LD_LIBRARY_PATH="$PREFIX/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

NPROC="$(nproc)"
mkdir -p "$SRC"

log()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[warn] %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31m[FAIL] %s\033[0m\n' "$*" >&2; exit 1; }

# fetch <dir> <url> <ref>
fetch() {
  local dir="$1" url="$2" ref="$3"
  if [[ -d "$SRC/$dir/.git" ]]; then
    git -C "$SRC/$dir" fetch --tags --depth 1 origin "$ref" -q 2>/dev/null || true
    git -C "$SRC/$dir" checkout -q "$ref" 2>/dev/null || \
      git -C "$SRC/$dir" checkout -q FETCH_HEAD
  else
    git clone --depth 1 --branch "$ref" --recurse-submodules "$url" "$SRC/$dir" -q \
      || die "clone failed: $url @ $ref"
  fi
}

# CMake's FindPkgConfig builds its find_library() HINTS list from the -L flags
# of the pkg_check_modules() call, IN MODULE ORDER, and it runs pkg-config with
# PKG_CONFIG_ALLOW_SYSTEM_LIBS=1 so system -L flags are emitted too. If a
# system module is listed first, /usr/lib/x86_64-linux-gnu lands ahead of
# /opt/hypr/lib and every library present in BOTH prefixes silently resolves to
# the older system copy (link succeeds for the .so, then fails on undefined
# symbols). We keep the overlapping libs in the prefix and assert the result.
AMBIGUOUS_LIBS='libinput|libwayland-|libxkbcommon|libdisplay-info|libsdbus-c\+\+|libseat'

# assert_prefix_libs <dir> : fail if an overlapping lib resolved to /usr.
assert_prefix_libs() {
  local dir="$1" cache="$SRC/$1/_build/CMakeCache.txt" bad
  [[ -f "$cache" ]] || return 0
  bad=$(grep -E "^pkgcfg_lib_[^:]*:FILEPATH=/usr/" "$cache" 2>/dev/null \
        | grep -E "$AMBIGUOUS_LIBS" || true)
  if [[ -n "$bad" ]]; then
    warn "$dir resolved prefix-shadowed libraries to the system copy:"
    printf '    %s\n' "$bad" >&2
    die "$dir: refusing to build against stale system libs"
  fi
}

# run <logname> <cmd...> : run quietly, but dump the tail of the log on failure.
run() {
  local name="$1"; shift
  mkdir -p "$SRC/logs"
  local logf="$SRC/logs/$name.log"
  if ! "$@" >>"$logf" 2>&1; then
    warn "step '$name' failed; last 30 lines of $logf:"
    tail -30 "$logf" >&2
    die "$name"
  fi
}

# build_meson <dir> [meson args...]
build_meson() {
  local dir="$1"; shift
  log "meson build: $dir"
  rm -rf "$SRC/$dir/_build"
  : >"$SRC/logs/$dir.log" 2>/dev/null || mkdir -p "$SRC/logs"
  run "$dir" meson setup "$SRC/$dir/_build" "$SRC/$dir" \
    --prefix="$PREFIX" --libdir=lib --buildtype=release \
    -Dc_link_args="-Wl,-rpath,$PREFIX/lib" \
    -Dcpp_link_args="-Wl,-rpath,$PREFIX/lib" \
    "$@"
  run "$dir" ninja -C "$SRC/$dir/_build" -j"$NPROC"
  run "$dir" sudo ninja -C "$SRC/$dir/_build" install
}

# build_cmake <dir> [cmake args...]
build_cmake() {
  local dir="$1"; shift
  log "cmake build: $dir"
  rm -rf "$SRC/$dir/_build"
  mkdir -p "$SRC/logs"
  run "$dir" cmake -S "$SRC/$dir" -B "$SRC/$dir/_build" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$PREFIX" \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DCMAKE_INSTALL_RPATH="$PREFIX/lib" \
    -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    "$@"
  assert_prefix_libs "$dir"
  run "$dir" cmake --build "$SRC/$dir/_build" -j"$NPROC"
  run "$dir" sudo cmake --install "$SRC/$dir/_build"
}

# build_autotools <dir> [configure args...]
build_autotools() {
  local dir="$1"; shift
  log "autotools build: $dir"
  mkdir -p "$SRC/logs"
  ( cd "$SRC/$dir" && [[ -f configure ]] ) || run "$dir" bash -c \
    "cd '$SRC/$dir' && NOCONFIGURE=1 ./autogen.sh"
  run "$dir" bash -c "cd '$SRC/$dir' && ./configure --prefix='$PREFIX' --libdir='$PREFIX/lib' $*"
  run "$dir" make -C "$SRC/$dir" -j"$NPROC"
  run "$dir" sudo make -C "$SRC/$dir" install
}

# Refresh the linker cache view for our prefix without touching ld.so.conf.
have_mod() { pkg-config --exists "$1" 2>/dev/null; }
mod_ver()  { pkg-config --modversion "$1" 2>/dev/null || echo ABSENT; }
