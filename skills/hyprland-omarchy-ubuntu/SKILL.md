---
name: hyprland-omarchy-ubuntu
description: >-
  Install, verify, repair or remove the Omarchy-style Hyprland desktop on an
  Ubuntu 24.04 machine, using the hyprland-omarchy-ubuntu repo. Use this skill
  whenever the user wants a Hyprland desktop on Ubuntu, mentions Omarchy on
  Ubuntu/Debian, asks to "set up Hyprland", "install my Hyprland desktop", "set
  up my desktop on this new machine", or to reproduce their existing Hyprland
  workstation somewhere else. Also use it for problems with an install this repo
  produced: the session won't start, no bar, no wallpaper, screen sharing is
  broken, a keybinding does nothing, the wrong GPU is being used, or the build
  fails part way through. Also use it to roll the whole thing back. Do NOT use it
  for Arch Linux (install real Omarchy there instead) or for Hyprland config help
  on an install this repo did not create.
---

# Omarchy-style Hyprland on Ubuntu 24.04

Drives `hyprland-omarchy-ubuntu`, which builds Hyprland 0.56.2 from source into
an isolated `/opt` prefix on Ubuntu 24.04 and installs an Omarchy-style desktop
alongside GNOME.

**Read this before running anything.** The install takes 60–150 minutes, mostly
building GCC 16, and it touches the login session. Both facts change how you
should sequence the work and what you tell the user.

## Locate the repo

```bash
for d in ~/dev/hyprland-omarchy-ubuntu ~/dev/hyprland-omarchy ~/hyprland-omarchy-ubuntu; do
  [ -f "$d/install.sh" ] && echo "REPO=$d" && break
done
```

If it is not present, clone it (private repo — the user needs `gh auth` or an SSH
key already working):

```bash
git clone git@github.com:dgriffin831/hyprland-omarchy-ubuntu.git ~/dev/hyprland-omarchy-ubuntu
```

## Before you install: check three things and say them out loud

```bash
. /etc/os-release && echo "$PRETTY_NAME $(uname -m)"   # want: Ubuntu 24.04 x86_64
df -h ~ /opt | cat                                      # want: 15G+ free for ~, 5G+ for /opt
lspci | grep -iE 'vga|3d controller'                    # note the GPU(s)
```

Then tell the user, in one short message, *before* starting:

* it will take 1–2.5 hours, most of it a GCC build
* it needs `sudo` and will prompt for the password early
* GNOME is untouched and stays selectable at the greeter
* it becomes the **default** session unless they want `--no-default-session`
* the session cannot be tested without logging out and back in

Ask whether Hyprland should be the default session. Do not assume.

## Install

Run the orchestrator; it does its own preflight and prints per-stage timings.

```bash
cd "$REPO" && ./install.sh --yes                        # or add --no-default-session
```

This is a long-running foreground build. Run it in the background and report
progress rather than blocking, and never kill it because it looks stalled — the
GCC and Hyprland stages produce no output for many minutes by design (each stage
logs to `~/dev/hyprland-build/logs/<project>.log`).

If a stage fails, the script prints the last 30 lines of that stage's log and the
exact resume command. Every stage is idempotent:

```bash
./install.sh --from 03        # resume from the stage that failed
./install.sh --only 05        # just re-apply configuration
./install.sh --list           # what the stages are
```

Diagnose from the printed log tail, not by guessing. The failure modes that
actually happen are tabulated in `docs/TROUBLESHOOTING.md#a-build-stage-fails` —
read that file rather than re-deriving them. The most common by far:

| Symptom | Cause |
| --- | --- |
| `refusing to build against stale system libs` | the prefix-shadowing guard fired — this is it working correctly, not a bug to bypass |
| `still lacks std::ranges::starts_with` | bad GCC build; `sudo rm -rf /opt/gcc16` and re-run `--from 01b` |
| meson/cmake "version too old" | stage `01c` was skipped |
| out of disk mid-GCC | needs ~15 GB in `~/dev/hyprland-build` |

**Never work around a guard.** `assert_prefix_libs()` and the GCC feature check
exist because the failures they catch otherwise appear hours later as an undefined
symbol or a broken session.

## Verify — before telling the user it worked

```bash
cd "$REPO" && tools/verify.sh              # ~100 offline checks
/opt/hypr/bin/Hyprland --verify-config     # the config the compositor will load
readelf -d /opt/hypr/bin/Hyprland | grep RUNPATH
ldd /usr/local/bin/waybar | grep -c '/opt/hypr'    # must be 0
ls /usr/share/wayland-sessions/hyprland.desktop
sudo grep '^Session=' /var/lib/AccountsService/users/$USER
```

That last command **needs `sudo`**: `/var/lib/AccountsService/users` is
`0700 root:root`, so a plain `test -f` as the user returns false even when the
file exists. Reporting "no session entry" from an unprivileged check is wrong.

Then state plainly what is and is not verified. You **cannot** verify the session
works — Hyprland cannot start from inside a running X11/Wayland session
(`libseat: Could not take control of session`), and it cannot be nested on noble.
Say so; do not imply a working desktop you have not seen.

Tell the user to log out, pick Hyprland, and try `Super`+`Return`,
`Super`+`Space`, `Super`+`K`.

## Repairing an existing install

Work from `docs/TROUBLESHOOTING.md`. Start with the logs, in this order:

```bash
head -20 ~/.local/state/hyprland/session.log    # the launcher logs its GPU decision here
hyprctl configerrors                             # in-session; config errors are NOT in the log
pgrep -a waybar hyprpaper mako hypridle
```

Three things that will mislead you if you do not know them:

1. **Config errors never appear in the log.** Grepping for `ERR ]` will report a
   clean config while the on-screen overlay is full of errors. Use
   `hyprctl configerrors` or `Hyprland --verify-config`.
2. **`AQ_DRM_DEVICES` is colon-separated**, so a PCI by-path name splits into
   garbage and the compositor dies with `Found no gpus to use`. The launcher
   resolves it to `/dev/dri/cardN` for exactly this reason — never "simplify" it
   back to a by-path name.
3. **`$PATH` in an `env =` line is a hyprlang variable, not a shell expansion**,
   so `env = PATH,/opt/hypr/bin:$PATH` silently breaks `PATH` for the whole
   session. The launcher exports it instead.

`docs/GOTCHAS.md` has the rest, each with the upstream source reference.

## Changing what the desktop opens

Three files are the user's and survive re-installs:

| File | Owns |
| --- | --- |
| `~/.config/hypr/apps.conf` | which terminal/browser/editor each bind opens |
| `~/.config/hypr/monitors.conf` | resolution, refresh, scale, position |
| `~/.config/hypr/local.conf` | anything else — sourced last, so it wins |

Everything else in `~/.config/{hypr,waybar,wofi,mako}` is **regenerated** by
`05-install.sh`. Edit it in the repo, or override from `local.conf`. Note that
`local.conf` *cannot* override the `$app` variables — hyprlang expands them at
parse time, before `local.conf` is sourced — so edit `apps.conf` directly.

After installing new applications:

```bash
"$REPO"/scripts/05-install.sh --regen-apps
```

Adding a monitor, then getting the real connector names:

```bash
hyprctl monitors | grep -E 'Monitor|availableModes'
```

See `docs/CUSTOMIZING.md`, including the per-terminal class/exec flag table you
need if you add a terminal to detection.

## Removing it

```bash
"$REPO"/scripts/99-uninstall.sh          # session default, session entry, configs
"$REPO"/scripts/99-uninstall.sh --full   # also /opt/hypr, /opt/gcc16, /opt/cmake, Waybar
```

Confirm with the user before `--full` — it discards a two-hour build. Pre-existing
configs are restored from `~/.local/share/omarchy-ubuntu-backup/manifest.tsv`.

## Ground rules

* **Ubuntu 24.04 x86_64 only.** On Arch, install real Omarchy instead. On other
  Ubuntu releases, say the pinned versions are noble-specific and untested rather
  than trying it silently.
* **Do not add a PPA and do not install a newer library over a system one.** The
  entire design is that nothing outside `/opt` changes, so GNOME survives a failed
  Hyprland session. A PPA that replaces `libstdc++6` breaks that guarantee.
* **Do not claim the desktop works.** You can prove the build, the isolation and
  the config parse. Only a login proves the session.
* **Report failures with the log tail**, not a summary.
