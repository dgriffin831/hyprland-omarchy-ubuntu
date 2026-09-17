# The reference machine

Everything in this repo was developed and verified on one workstation. It is
documented here so you can tell which observations are universal and which are
"true on that box" — and because the *shape* of the machine explains several
design choices.

| | |
| --- | --- |
| Model | Dell Pro Max Tower T2 (FCT2250) |
| CPU | Intel Core Ultra 9 285K, 24 cores |
| RAM | 62 GiB |
| iGPU | Intel Arrow Lake-U graphics — `00:02.0`, `i915`/`xe`, **no connected outputs** |
| dGPU | NVIDIA RTX 2000 Ada Generation — `02:00.0`, driver **595.84** (open kernel module, explicit sync) |
| Display | single 3440x1440 ultrawide @ 120 Hz on `DP-5`, wired to the NVIDIA card |
| OS | Ubuntu 24.04.4 LTS (noble), kernel 6.17.0-oem |
| Stack | mesa 25.2.8, libdrm 2.4.125, system GCC 13.3.0 |
| Display manager | GDM3, GNOME left installed and selectable |
| Managed | yes — CrowdStrike-managed corporate machine |

Built on 2026-09-16. Sources live in `~/dev/hyprland-build`, this repo in
`~/dev/hyprland-omarchy-ubuntu`.

## What this machine's shape forced

**The hybrid GPU with outputs on the dGPU.** The Intel iGPU enumerates *first*
and has no connected connector. Leaving the choice to aquamarine would make Intel
the render device and force a slower multi-GPU copy path. That is why
`config/session/hyprland-session` scores cards by *driver preference* **and**
*having a connected output*, rather than just taking the first card — and why
that runs at login instead of being written into a config file.

**The corporate-managed OS.** A GCC PPA would replace the system `libstdc++6` on a
machine other software depends on. That constraint produced the entire
`/opt`-plus-RPATH isolation design, which turned out to be the right call
independent of the managed-machine concern: it also makes the whole thing
removable with one `rm -rf`.

**noble specifically.** Every pinned version in
[ARCHITECTURE.md](ARCHITECTURE.md#why-so-much-gets-built-from-source) exists to
paper over a *24.04* gap. On 25.04 or 26.04 most of stage 02 becomes unnecessary,
and the versions pinned here may be older than what those releases ship — which
would then trigger the prefix-shadowing guard rather than silently downgrading
you. That is deliberate.

**A desktop, not a laptop.** No battery, no touchpad. So the laptop behaviours
(waybar battery module, suspend-on-idle, 3-finger workspace gesture) are gated on
detection and are exercised by the detection functions rather than by daily use —
see [VERIFICATION.md](VERIFICATION.md).

**The 3440x1440 ultrawide.** The wallpaper generator used to hardcode that
resolution; it now reads the largest connected mode from `/sys/class/drm/*/modes`.

## What is not machine-specific

The 137 keybindings, the seven palettes, the waybar layout, the Omarchy menu
routes, and every gotcha in [GOTCHAS.md](GOTCHAS.md) are properties of Hyprland
0.56 / Ubuntu 24.04, not of this hardware.
