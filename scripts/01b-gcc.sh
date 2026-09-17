#!/usr/bin/env bash
# Stage 1b: build a modern GCC into /opt/gcc<major>.
#
# WHY GCC 16: Hyprland 0.56.2 uses std::ranges::starts_with (P1659R3). That is
# NOT in libstdc++ 15 -- __cpp_lib_ranges_starts_ends_with is undefined there --
# and it first appears in libstdc++ 16. hyprwire additionally needs
# std::vector::append_range, which requires libstdc++ >= 15. Ubuntu 24.04 ships
# GCC 13 (14 in the repos), so neither is available.
#
# We deliberately do NOT install a gcc PPA: that would replace the system
# libstdc++6 runtime on a managed machine. GCC lives in /opt/gcc16 and every
# Hyprland binary gets an RPATH to its runtime, so only our compositor stack
# uses it. `sudo rm -rf /opt/gcc16` reverts the toolchain completely.
#
# --disable-bootstrap is safe (we build with an already-modern host compiler)
# and roughly halves build time.

source "$(dirname "$(readlink -f "$0")")/lib.sh"

GCC_VER="${GCC_VER:-16.2.0}"
GCC_MAJOR="${GCC_VER%%.*}"
GCC_PREFIX="/opt/gcc${GCC_MAJOR}"

if [[ -x "$GCC_PREFIX/bin/g++-$GCC_MAJOR" ]]; then
  log "GCC $GCC_MAJOR already present: $("$GCC_PREFIX/bin/g++-$GCC_MAJOR" --version | head -1)"
  exit 0
fi

log "installing GCC bootstrap deps"
sudo apt-get install -y --no-install-recommends \
  libgmp-dev libmpfr-dev libmpc-dev libisl-dev flex bison texinfo >/dev/null

# Prefer the newest compiler we already have as the host compiler. GCC 14 is a
# perfectly capable host for building GCC 16.
if [[ -x /opt/gcc15/bin/g++-15 ]]; then
  export CC=/opt/gcc15/bin/gcc-15 CXX=/opt/gcc15/bin/g++-15
  export LD_LIBRARY_PATH="/opt/gcc15/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
else
  export CC=gcc-14 CXX=g++-14
fi
# Don't leak our prefix RPATH into the compiler build.
unset LDFLAGS

cd "$SRC" || die "cannot cd to $SRC"
if [[ ! -f "gcc-$GCC_VER.tar.xz" ]]; then
  log "downloading gcc-$GCC_VER"
  curl -sSL -O "https://ftp.gnu.org/gnu/gcc/gcc-$GCC_VER/gcc-$GCC_VER.tar.xz"
fi
[[ -d "gcc-$GCC_VER" ]] || { log "extracting gcc-$GCC_VER"; tar -xf "gcc-$GCC_VER.tar.xz"; }

rm -rf "$SRC/gcc-build-$GCC_MAJOR" && mkdir -p "$SRC/gcc-build-$GCC_MAJOR"
log "configuring gcc $GCC_VER"
run "gcc$GCC_MAJOR" bash -c "cd '$SRC/gcc-build-$GCC_MAJOR' && '$SRC/gcc-$GCC_VER/configure' \
  --prefix='$GCC_PREFIX' \
  --enable-languages=c,c++ \
  --disable-multilib \
  --disable-bootstrap \
  --program-suffix=-$GCC_MAJOR \
  --with-system-zlib \
  --enable-default-pie"

log "building gcc $GCC_VER with $NPROC jobs (this takes a while)"
run "gcc$GCC_MAJOR" make -C "$SRC/gcc-build-$GCC_MAJOR" -j"$NPROC"
run "gcc$GCC_MAJOR" sudo make -C "$SRC/gcc-build-$GCC_MAJOR" install-strip

"$GCC_PREFIX/bin/g++-$GCC_MAJOR" --version | head -1

# Verify the exact feature that forced this build.
cat > /tmp/gcc-feature-check.cpp <<'EOF'
#include <algorithm>
#include <ranges>
#include <string_view>
int main() {
    std::string_view a = "abc", b = "ab";
    return std::ranges::starts_with(a, b) ? 0 : 1;
}
EOF
if "$GCC_PREFIX/bin/g++-$GCC_MAJOR" -std=gnu++26 /tmp/gcc-feature-check.cpp -o /tmp/gcc-feature-check 2>/dev/null; then
  echo "GCC $GCC_MAJOR sanity check: std::ranges::starts_with OK"
  rm -f /tmp/gcc-feature-check
else
  die "GCC $GCC_MAJOR still lacks std::ranges::starts_with"
fi
rm -f /tmp/gcc-feature-check.cpp
