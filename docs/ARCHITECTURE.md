# Architecture

## The isolation guarantee

This is the single most important property of the build, and everything else is
downstream of it: **nothing installed here can affect the existing desktop.**

Ubuntu 24.04 is far behind what Hyprland 0.56 requires, so a large amount of
software has to be built. The obvious way — a GCC PPA, `sudo make install` into
`/usr/local`, a newer `libinput` over the system one — would replace core runtime
libraries that GNOME, Chrome and (on a managed machine) corporate tooling depend
on. That is unacceptable on a machine you rely on.

Instead:

* Everything new lives in **`/opt/hypr`** (libraries, headers, binaries) and
  **`/opt/gcc16`** (compiler + its libstdc++).
* Build-only tools live in **`/opt/cmake`** and **`/opt/meson-venv`**.
* Every binary is linked with an explicit **`RPATH`**, so it finds our libraries
  without any environment variable:

  ```console
  $ readelf -d /opt/hypr/bin/Hyprland | grep RUNPATH
  Library runpath: [/opt/hypr/lib:/opt/gcc16/lib64]
  ```

* **`/opt/hypr/lib` is never added to `ld.so.conf`** and `LD_LIBRARY_PATH` is
  never exported into the session. The system `libinput` (1.25.0),
  `libxkbcommon` (1.6.0), `libwayland` (1.22) and `libstdc++6` are untouched.
* No PPA is added. Every APT package installed is a plain noble package.

Consequences worth stating plainly:

* GNOME keeps working, byte-identically, and stays selectable at the greeter.
* `sudo rm -rf /opt/hypr /opt/gcc16 /opt/cmake /opt/meson-venv` reverts the
  entire toolchain. `scripts/99-uninstall.sh --full` does exactly that.
* Waybar is deliberately built against **system** libraries, not the prefix —
  see below.

## Why so much gets built from source

Hard blockers found on noble, and what each is resolved with:

| Requirement | noble ships | Resolution |
| --- | --- | --- |
| `hyprland` | *not packaged* | build from source |
| CMake >= 3.30 | 3.28.3 | pinned CMake 3.31.12 in `/opt/cmake` |
| Meson >= 1.4 | 1.3.2 | pinned Meson 1.12 in `/opt/meson-venv` |
| libstdc++ 16 (`std::ranges::starts_with`) | GCC 13/14 | **GCC 16.2.0 in `/opt/gcc16`** |
| libstdc++ 15 (`vector::append_range`, hyprwire) | GCC 13/14 | same |
| `lua >= 5.5 < 5.6` | 5.4.6 | Lua 5.5.1 |
| `wayland-server >= 1.22.91` | 1.22.0 | wayland 1.26.0 |
| `wayland-protocols >= 1.49` | 1.45 | 1.49 |
| `xkbcommon >= 1.11.0` | 1.6.0 | 1.13.2 |
| `libinput >= 1.29` | 1.25.0 | 1.31.3 |
| `sdbus-c++ >= 2.0` | 1.4.0 | 2.3.1 |
| `libdisplay-info >= 0.2` | 0.1.1 | 0.2.0 |
| `xcb-errors` | *not packaged* | 1.0.1 |
| `iniparser` pkg-config | lib but no `.pc` | shim `.pc` pointing at the system copy |
| `hyprtoolkit` pango | pango 1.52.1 | pinned v0.5.4 (v0.6.0 needs pango 1.56) |
| `hyprland-qtutils` Qt6 | Qt 6.4.2 | zenity shim for `hyprland-dialog` |
| xdph PipeWire | 1.0.5 | use repo `xdg-desktop-portal-wlr` instead |

Already new enough thanks to the OEM/HWE stack on the reference machine: mesa
25.2.8, libdrm 2.4.125, NVIDIA 595.84 (open kernel module, explicit sync).

### The GCC 16 requirement is not negotiable

Hyprland 0.56.2 uses `std::ranges::starts_with` (P1659R3). That is **not** in
libstdc++ 15 — `__cpp_lib_ranges_starts_ends_with` is undefined there — and first
appears in libstdc++ 16. `hyprwire` additionally needs
`std::vector::append_range`, which requires libstdc++ >= 15.

`scripts/01b-gcc.sh` therefore builds GCC 16.2.0, and then *proves* the feature
exists by compiling a three-line program that uses it. It configures with
`--disable-bootstrap` (safe: the host compiler is already modern) which roughly
halves build time.

## Build order and why

```
01-deps        APT packages. Nothing here is a PPA.
01b-gcc        The compiler, because everything after it needs libstdc++ 16.
01c-buildtools CMake and Meson, because 02+ are cmake/meson projects.
02-prereqs     Base libraries. Order matters: see the pkg-config trap below.
03-hyprland    hyprwm's own stack, then the compositor, then its tools.
               hyprtoolkit must precede hyprpaper/hyprsunset (they draw with it).
04-desktop     Waybar and hyprpicker.
05-install     Configuration, detection, session entry, portals.
```

## The pkg-config prefix-shadowing trap

This one silently produces a binary that links and then dies on an undefined
symbol, so it is worth understanding.

CMake's `FindPkgConfig` builds its `find_library()` `HINTS` list from the `-L`
flags of a `pkg_check_modules()` call **in module order**, and it runs
`pkg-config` with `PKG_CONFIG_ALLOW_SYSTEM_LIBS=1` so system `-L` flags are
emitted too. If a *system* module is listed first, `/usr/lib/x86_64-linux-gnu`
lands ahead of `/opt/hypr/lib`, and any library present in **both** prefixes
resolves to the older system copy. The shared object still links; it fails at the
first undefined symbol.

This bit aquamarine: `libseat` is the first module in its `pkg_check_modules()`
list, and noble's `libseat` satisfied the version requirement, which dragged in
the system `libinput` 1.25 despite pkg-config reporting 1.31.3.

Two mitigations, both in the repo:

1. `02-prereqs.sh` builds `libseat` 0.9.3 into the prefix even though noble's
   0.8.0 would satisfy the requirement — purely so the prefix path sorts first.
2. `assert_prefix_libs()` in `scripts/lib.sh` greps `CMakeCache.txt` after
   configure and **fails the build** if any overlapping library
   (`libinput`, `libwayland-*`, `libxkbcommon`, `libdisplay-info`, `libsdbus-c++`,
   `libseat`) resolved to `/usr`.

## Why Waybar is built against system libraries

GTK3 links the system `libwayland-client`. If Waybar also linked the prefix's
libwayland 1.26, the process would hold two copies of `libwayland-client` and
crash. Wayland is wire-compatible across versions, so a system-built Waybar talks
to our 1.26 compositor perfectly.

`04-desktop.sh` therefore unsets `PKG_CONFIG_PATH`, `CMAKE_PREFIX_PATH`,
`LDFLAGS` and `LD_LIBRARY_PATH` for the Waybar build, and uses `gcc-14`. It also
picks up `spdlog` (needs >= 1.15.2, noble has 1.12) and `gtk-layer-shell` (needs
>= 0.9.0, noble has 0.8.2) from Meson wraps, and uses the **pulseaudio** backend
because `wireplumber` support needs 0.5 and noble has 0.4.17 —
`pipewire-pulse` provides the PulseAudio interface, so nothing is lost.

## Screen sharing: `xdg-desktop-portal-wlr`, not `-hyprland`

`xdg-desktop-portal-hyprland` >= 1.3.4 requires `libpipewire-0.3` >= 1.1.82 and
noble ships 1.0.5. Building a newer PipeWire *client* against the system's 1.0.5
*daemon* breaks at runtime, and replacing the daemon is exactly the kind of
system-wide change this design forbids.

`xdg-desktop-portal-wlr` works instead because Hyprland implements
`zwlr_screencopy_manager_v1`, and xdpw + PipeWire both come from the repos, so
they are version-consistent by construction.

Trade-off: xdpw captures whole outputs, so a screen share offers monitors rather
than a per-window picker. Revisit if a newer PipeWire ever lands in noble.

## Nothing machine-specific is checked in

The configuration is written once and detected per machine, because the reference
machine's facts (NVIDIA dGPU driving the only display, a 3440x1440 ultrawide on
`DP-5`, ghostty as the terminal) are true of exactly one computer.

| Machine fact | Where it is decided |
| --- | --- |
| which GPU renders | **runtime**, `config/session/hyprland-session` |
| NVIDIA vendor env (`GBM_BACKEND`, ...) | **runtime**, same file, gated on the kernel module |
| terminal / browser / editor / ... | install time → `~/.config/hypr/apps.conf` + `apps.env` |
| monitor layout | install time → `~/.config/hypr/monitors.conf` (then yours) |
| battery present → waybar module, suspend-on-idle | install time |
| touchpad present → 3-finger workspace gesture | install time |
| wallpaper resolution | every wallpaper change, from `/sys/class/drm/*/modes` |

GPU selection is deliberately at *runtime*, not install time: swapping a card,
plugging in an eGPU, or installing the NVIDIA driver afterwards then needs no
reinstall. See `pick_card()` in `config/session/hyprland-session` — it scores
cards that have a connected connector and prefers a discrete GPU, then hands
aquamarine a colon-free `/dev/dri/cardN` (see [GOTCHAS.md](GOTCHAS.md) for why
the colon matters).
