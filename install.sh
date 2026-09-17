#!/usr/bin/env bash
# One-shot installer for the Omarchy-style Hyprland desktop on Ubuntu 24.04.
#
#   ./install.sh                    run every stage in order
#   ./install.sh --from 03          resume from stage 03 (after a failure)
#   ./install.sh --only 05          run a single stage
#   ./install.sh --no-default-session   install, but leave GNOME as the default
#   ./install.sh --yes              don't ask for confirmation
#   ./install.sh --list             show the stages and exit
#
# Expect 60-150 minutes on a modern desktop: most of it is GCC 16, which has to
# be built because Hyprland 0.56 needs libstdc++ 16 and noble ships 13/14.
# Every stage is idempotent, so re-running after a failure is safe and cheap.
#
# GNOME is left completely intact and stays selectable at the login screen.
set -euo pipefail

HERE="$(dirname "$(readlink -f "$0")")"
SRC="${SRC:-$HOME/dev/hyprland-build}"

STAGES=(
  "01-deps.sh|APT build and runtime dependencies"
  "01b-gcc.sh|GCC 16.2.0 -> /opt/gcc16 (the long one)"
  "01c-buildtools.sh|pinned CMake + Meson -> /opt"
  "02-prereqs.sh|base libs noble ships too old -> /opt/hypr"
  "03-hyprland.sh|hyprwm stack + Hyprland 0.56.2 -> /opt/hypr"
  "04-desktop.sh|Waybar 0.15.0 + hyprpicker"
  "05-install.sh|configs, fonts, session entry, portals, theme"
)

FROM=""
ONLY=""
ASSUME_YES=false
PASSTHRU=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --from) FROM="${2:?--from needs a stage prefix, e.g. 03}"; shift 2 ;;
    --only) ONLY="${2:?--only needs a stage prefix, e.g. 05}"; shift 2 ;;
    --yes|-y) ASSUME_YES=true; shift ;;
    --no-default-session|--regen-apps|--regen-monitors)
      PASSTHRU+=("$1"); shift ;;          # forwarded to 05-install.sh
    --list)
      for s in "${STAGES[@]}"; do printf '  %-20s %s\n' "${s%%|*}" "${s#*|}"; done
      exit 0 ;;
    -h|--help) awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$(readlink -f "$0")"; exit 0 ;;
    *) echo "install.sh: unknown option '$1' (try --help)" >&2; exit 2 ;;
  esac
done

bold()  { printf '\033[1m%s\033[0m\n' "$*"; }
log()   { printf '\n\033[1;34m######## %s\033[0m\n' "$*"; }
warn()  { printf '\033[1;33m[warn] %s\033[0m\n' "$*" >&2; }
die()   { printf '\033[1;31m[FAIL] %s\033[0m\n' "$*" >&2; exit 1; }

# ------------------------------------------------------------------ preflight
log "preflight"

[[ $EUID -ne 0 ]] || die "run this as your normal user, not root (it calls sudo itself)"
[[ "$(uname -m)" == x86_64 ]] || die "only x86_64 is supported (found $(uname -m))"

. /etc/os-release 2>/dev/null || die "cannot read /etc/os-release"
printf '  %-22s %s\n' "distro" "${PRETTY_NAME:-unknown}"
if [[ "${VERSION_CODENAME:-}" != noble ]]; then
  warn "written and verified on Ubuntu 24.04 (noble); other releases are untested"
  warn "in particular the pinned library versions assume noble's package set"
fi

command -v sudo >/dev/null || die "sudo is required"
sudo -v || die "sudo authentication failed"

for tool in git curl tar; do
  command -v "$tool" >/dev/null || die "$tool is required (sudo apt-get install $tool)"
done

curl -fsS --max-time 10 -o /dev/null https://github.com \
  || die "no network access to github.com; every stage needs to fetch sources"

# GCC alone unpacks to ~4GB of sources and ~7GB of build tree; the hyprwm stack
# and Waybar add a few more. 25GB is comfortable, 15GB is tight.
mkdir -p "$SRC"
avail_src=$(df -BG --output=avail "$SRC" | tail -1 | tr -dc '0-9')
avail_opt=$(df -BG --output=avail /opt 2>/dev/null | tail -1 | tr -dc '0-9')
printf '  %-22s %sG free\n' "$SRC" "$avail_src"
printf '  %-22s %sG free\n' "/opt" "${avail_opt:-?}"
(( avail_src >= 15 )) || die "need at least 15G free for the build tree at $SRC (have ${avail_src}G)"
(( ${avail_opt:-99} >= 5 )) || die "need at least 5G free on /opt (have ${avail_opt}G)"

printf '  %-22s %s\n' "build jobs" "$(nproc)"
printf '  %-22s %s\n' "GPU(s)" \
  "$(lspci 2>/dev/null | grep -iE 'vga|3d controller' | sed 's/.*: //' | paste -sd'; ' || echo unknown)"

if ! $ASSUME_YES; then
  echo
  bold "This builds a compiler and a compositor from source into /opt."
  echo "Nothing replaces a system library, and GNOME stays selectable at login."
  echo "See README.md for what it touches and scripts/99-uninstall.sh to undo it."
  read -r -p "Continue? [y/N] " reply
  [[ "$reply" =~ ^[Yy]$ ]] || die "aborted"
fi

# -------------------------------------------------------------------- stages
started_all=$SECONDS
ran=0
skipped=0

for entry in "${STAGES[@]}"; do
  script="${entry%%|*}"
  desc="${entry#*|}"
  prefix="${script%%-*}"

  if [[ -n "$ONLY" && "$prefix" != "$ONLY" ]]; then skipped=$((skipped+1)); continue; fi
  if [[ -z "$ONLY" && -n "$FROM" ]]; then
    if [[ "$prefix" == "$FROM" ]]; then FROM=""; else skipped=$((skipped+1)); continue; fi
  fi

  [[ -x "$HERE/scripts/$script" ]] || die "missing or non-executable: scripts/$script"

  log "$script - $desc"
  started=$SECONDS
  args=()
  [[ "$script" == 05-install.sh ]] && args=("${PASSTHRU[@]+"${PASSTHRU[@]}"}")
  if ! "$HERE/scripts/$script" ${args[@]+"${args[@]}"}; then
    echo
    die "stage $script failed. Fix the cause, then resume with:
       $0 --from $prefix"
  fi
  printf '\n\033[1;32m[ok] %s in %dm%02ds\033[0m\n' \
    "$script" $(( (SECONDS-started)/60 )) $(( (SECONDS-started)%60 ))
  ran=$((ran+1))
done

if [[ -n "$FROM" ]]; then die "--from '$FROM' matched no stage (see --list)"; fi
if [[ -n "$ONLY" ]] && (( ran == 0 )); then die "--only '$ONLY' matched no stage (see --list)"; fi

# ------------------------------------------------------------------- summary
log "done: $ran stage(s) in $(( (SECONDS-started_all)/60 ))m$(( (SECONDS-started_all)%60 ))s"
if [[ -x /opt/hypr/bin/Hyprland ]]; then
  printf '  %s\n' "$(/opt/hypr/bin/Hyprland --version 2>/dev/null | head -1)"
fi
cat <<'EOF'

  Next: log out, and pick Hyprland at the greeter (it is the default unless you
  passed --no-default-session; GNOME is still in the session list).

  First things to try:   Super+Return  terminal
                         Super+Space   Omarchy menu
                         Super+K       searchable keybinding cheatsheet

  If the session does not come up, pick GNOME and read:
      ~/.local/state/hyprland/session.log
  Nothing about the GNOME session depends on any of this.
EOF
