#!/usr/bin/env bash
# Repository self-check. Everything here can run WITHOUT logging into Hyprland,
# which matters because a compositor is otherwise only testable by using it.
#
#   tools/verify.sh              offline checks (fast, no network, no sudo)
#   tools/verify.sh --network    also resolve every pinned git ref, download URL
#                                and APT package name
#
# Exit status is the number of failed checks, so it works as a CI gate.
set -uo pipefail

REPO="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
cd "$REPO"

NETWORK=false
[[ "${1:-}" == --network ]] && NETWORK=true

pass=0; fail=0; skip=0
ok()   { printf '  \033[32m✓\033[0m %s\n' "$*"; pass=$((pass+1)); }
bad()  { printf '  \033[31m✗\033[0m %s\n' "$*"; fail=$((fail+1)); }
nope() { printf '  \033[33m-\033[0m %s\n' "$*"; skip=$((skip+1)); }
head_() { printf '\n\033[1;34m== %s\033[0m\n' "$*"; }

SHELL_FILES=(install.sh scripts/*.sh config/bin/* config/session/hyprland-session)

# --------------------------------------------------------------- shell syntax
head_ "shell syntax"
for f in "${SHELL_FILES[@]}"; do
  if bash -n "$f" 2>/dev/null; then ok "bash -n $f"; else bad "bash -n $f"; fi
done

head_ "shellcheck"
if command -v shellcheck >/dev/null; then
  if shellcheck -x -S warning "${SHELL_FILES[@]}"; then
    ok "shellcheck clean at warning level"
  else
    bad "shellcheck reported findings"
  fi
else
  nope "shellcheck not installed (sudo apt-get install shellcheck)"
fi

head_ "executable bits"
for f in "${SHELL_FILES[@]}"; do
  [[ -x "$f" ]] && ok "+x $f" || bad "not executable: $f"
done

# ------------------------------------------------------------------ waybar json
# config.jsonc is JSON with // comments; Waybar accepts them, python does not, so
# strip them the same way before validating. Both the desktop form and the
# laptop form (battery module enabled) must parse.
head_ "waybar config"
python3 - <<'PY' && ok "config.jsonc parses (desktop and battery variants)" || bad "config.jsonc is not valid JSON"
import json, re, sys, pathlib
raw = pathlib.Path('config/waybar/config.jsonc').read_text()
def strip(t):
    out = []
    for line in t.splitlines():
        s = line.lstrip()
        if s.startswith('//'):
            continue
        out.append(line)
    return '\n'.join(out)
desktop = json.loads(strip(raw))
laptop  = json.loads(strip(raw.replace('//"battery",', '"battery",')))
assert 'battery' not in desktop['modules-right'], 'battery must be commented out by default'
assert 'battery' in laptop['modules-right'], 'the battery sed target no longer matches'
for m in laptop['modules-left'] + laptop['modules-center'] + laptop['modules-right']:
    base = m.split('#')[0]
    if base.startswith(('hyprland/', 'custom/')) or base in ('tray',):
        continue
    assert base in laptop, f'module {base} listed but not configured'
assert 'battery' in laptop, 'battery module referenced but not defined'
PY

# waybar's stylesheet must style every module that can appear.
head_ "waybar stylesheet"
missing=()
for sel in cpu memory temperature battery bluetooth network pulseaudio tray idle_inhibitor; do
  grep -q "#$sel" config/waybar/style.css || missing+=("$sel")
done
if ((${#missing[@]} == 0)); then ok "every module has a CSS rule"
else bad "no CSS for: ${missing[*]}"; fi

# ------------------------------------------------------------------- themes
# Every palette must define every key omarchy-theme-set interpolates, or a theme
# switch silently emits "rgb()" and Hyprland rejects the generated file.
head_ "theme palettes"
REQUIRED_KEYS=(NAME GHOSTTY_THEME BG BG_ALT SURFACE BORDER FG FG_DIM DIM
               ACCENT ACCENT2 OK WARN ERR INFO)
for t in config/themes/*.env; do
  miss=()
  for k in "${REQUIRED_KEYS[@]}"; do
    grep -qE "^$k=" "$t" || miss+=("$k")
  done
  if ((${#miss[@]} == 0)); then ok "$(basename "$t") defines all ${#REQUIRED_KEYS[@]} keys"
  else bad "$(basename "$t") missing: ${miss[*]}"; fi
  # Colours are bare hex (no leading #): they get interpolated into both
  # rgb(xxxxxx) for hyprlang and #xxxxxx for GTK CSS.
  #
  # WALLPAPER is exempt: it is an optional path to a per-theme image, not a
  # colour. Its target is deliberately NOT checked for existence - it may live
  # outside the repo, and omarchy-theme-set already warns once and falls back to
  # the generated gradient on a machine that does not have it.
  while IFS='=' read -r k v; do
    case "$k" in NAME|GHOSTTY_THEME|WALLPAPER|''|\#*) continue ;; esac
    [[ "$v" =~ ^[0-9a-fA-F]{6}$ ]] || bad "$(basename "$t"): $k='$v' is not 6 bare hex digits"
  done < "$t"
done

# ------------------------------------------------------------------- keybinds
# A duplicate mods+key silently shadows the earlier bind.
head_ "keybindings"
dupes=$(grep -oE '^bind[elmn]*[[:space:]]*=[[:space:]]*[^,]*,[^,]*' config/hypr/bindings.conf \
        | sed -E 's/^bind[elmn]*[[:space:]]*=[[:space:]]*//; s/[[:space:]]+/ /g; s/ ,/,/' \
        | sort | uniq -d)
# ALT,Tab and $mainMod,S are deliberately bound twice (two dispatchers per press).
dupes=$(grep -vE '^(ALT|ALT SHIFT), ?Tab$' <<<"$dupes")
if [[ -z "$dupes" ]]; then ok "no accidental duplicate binds"
else bad "duplicate binds:"; printf '      %s\n' "$dupes"; fi

nbinds=$(grep -cE '^bind[elmn]*[[:space:]]*=' config/hypr/bindings.conf)
(( nbinds > 100 )) && ok "$nbinds binds declared" || bad "only $nbinds binds - bindings.conf looks truncated"

# --------------------------------------------------- hyprland config parse
# Hyprland can validate a config without a seat. Run it against a THROWAWAY HOME
# holding the repo's configs, so this checks what the repo ships rather than
# whatever is currently installed.
head_ "hyprland config parse"
if [[ -x /opt/hypr/bin/Hyprland ]]; then
  sandbox=$(mktemp -d)
  mkdir -p "$sandbox/.config/hypr" "$sandbox/.local/share/omarchy-ubuntu/bin"
  cp config/hypr/*.conf "$sandbox/.config/hypr/"
  : > "$sandbox/.config/hypr/local.conf"
  # theme.conf ships as a real palette, so no generation step is needed here.
  out=$(HOME="$sandbox" XDG_CONFIG_HOME="$sandbox/.config" \
        /opt/hypr/bin/Hyprland --verify-config \
        -c "$sandbox/.config/hypr/hyprland.conf" 2>&1)
  rc=$?
  if (( rc == 0 )) && ! grep -qiE 'error|invalid|unknown|missing' <<<"$out"; then
    ok "Hyprland --verify-config: clean"
  else
    bad "Hyprland --verify-config reported problems:"
    printf '      %s\n' "$out" | head -30
  fi
  rm -rf "$sandbox"
else
  nope "/opt/hypr/bin/Hyprland not built here; cannot parse-check the config"
fi

# ------------------------------------------------------------ cross-references
head_ "cross-references"
# Every $var used must be defined, or hyprlang errors at parse time. Only the
# files hyprland.conf actually sources count: hyprlock/hypridle/hyprpaper are
# separate programs with their own parsers (and hyprlock's $USER is its own
# built-in). Comment lines are stripped -- envs.conf discusses $PATH in prose.
HYPR_SOURCED=(config/hypr/hyprland.conf config/hypr/apps.conf config/hypr/theme.conf
              config/hypr/envs.conf config/hypr/monitors.conf config/hypr/input.conf
              config/hypr/looknfeel.conf config/hypr/windowrules.conf
              config/hypr/bindings.conf config/hypr/autostart.conf)
nocomment() { sed -E 's/^[[:space:]]*#.*$//' "$@"; }
defined=$(nocomment "${HYPR_SOURCED[@]}" | grep -oE '^\$[A-Za-z_]+' | tr -d '$' | sort -u)
used=$(nocomment "${HYPR_SOURCED[@]}" | grep -oE '\$[A-Za-z_]+' | tr -d '$' | sort -u)
undef=$(comm -13 <(printf '%s\n' "$defined") <(printf '%s\n' "$used"))
if [[ -z "$undef" ]]; then ok "every \$var used is defined"
else bad "undefined hyprlang vars: $(tr '\n' ' ' <<<"$undef")"; fi

# Helper scripts referenced from configs must exist. "omarchy-ubuntu" is the
# share directory, not a command, so it is excluded.
for ref in $(grep -hoE 'omarchy-[a-z-]+' "${HYPR_SOURCED[@]}" config/waybar/config.jsonc \
             | grep -vx 'omarchy-ubuntu' | sort -u); do
  [[ -f "config/bin/$ref" ]] && ok "config/bin/$ref exists" || bad "referenced but missing: config/bin/$ref"
done

# Nothing outside apps.conf may name a specific application: that is exactly the
# hardcoding that made this repo machine-specific in the first place.
head_ "no hardcoded applications"
leaks=$(grep -rnE '\b(ghostty|kitty|wezterm|chromium|google-chrome|firefox|1password|signal-desktop|spotify)\b' \
          config/hypr config/waybar config/wofi config/mako 2>/dev/null \
        | grep -vE '^config/hypr/apps\.conf:' \
        | grep -vE '^[^:]+:[0-9]+:[[:space:]]*(#|//)' || true)
# The two remaining name-bearing lines are templates the installer rewrites, so
# assert the rewrite targets still match rather than banning the names.
grep -q '^term=' config/wofi/config \
  || bad "config/wofi/config has no term= line for 05-install.sh to rewrite"
if [[ -z "$leaks" ]]; then ok "no app names outside apps.conf"
else bad "hardcoded app names found:"; printf '      %s\n' "$leaks"; fi

# ------------------------------------------------------------------- network
if $NETWORK; then
  head_ "pinned git refs"
  # Every fetch <dir> <url> <ref> in the build scripts must resolve upstream.
  while read -r url ref; do
    if git ls-remote --exit-code "$url" "refs/tags/$ref" >/dev/null 2>&1 ||
       git ls-remote --exit-code "$url" "refs/heads/$ref" >/dev/null 2>&1; then
      ok "$ref @ ${url##*/}"
    else
      bad "cannot resolve $ref in $url"
    fi
  done < <(grep -hoE '^\s*fetch\s+\S+\s+(https\S+)\s+(\S+)' scripts/*.sh \
           | awk '{print $3, $4}' | sort -u)

  head_ "download URLs"
  for url in \
    "https://ftp.gnu.org/gnu/gcc/gcc-16.2.0/gcc-16.2.0.tar.xz" \
    "https://www.lua.org/ftp/lua-5.5.1.tar.gz" \
    "https://github.com/Kitware/CMake/releases/download/v3.31.12/cmake-3.31.12-linux-x86_64.tar.gz" \
    "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip"
  do
    code=$(curl -sIL -o /dev/null -w '%{http_code}' --max-time 25 "$url")
    [[ "$code" == 200 ]] && ok "$code ${url##*/}" || bad "$code ${url##*/} ($url)"
  done

  head_ "APT package names"
  # Extract every package from the apt-get install lines and confirm the archive
  # actually has it -- a typo here is an install that dies 40 minutes in.
  pkgs=$(grep -hA6 'apt-get install' scripts/0*.sh \
         | grep -oE '^\s+[a-z0-9][a-z0-9.+-]+( [a-z0-9][a-z0-9.+-]+)*\s*\\?$' \
         | tr -s ' \\' '\n' | grep -vE '^$|^-|^\|\|$|^sudo$|^apt-get$|^install$|^-y$' | sort -u)
  n_missing=0
  for p in $pkgs; do
    apt-cache show "$p" >/dev/null 2>&1 || { bad "no such package: $p"; n_missing=$((n_missing+1)); }
  done
  (( n_missing == 0 )) && ok "all $(wc -w <<<"$pkgs") APT package names resolve"
else
  head_ "network checks"
  nope "skipped (pass --network to resolve git refs, URLs and APT packages)"
fi

# ------------------------------------------------------------------- summary
printf '\n\033[1m%d passed, %d failed, %d skipped\033[0m\n' "$pass" "$fail" "$skip"
exit "$fail"
