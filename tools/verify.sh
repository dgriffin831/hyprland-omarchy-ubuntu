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
REQUIRED_KEYS=(NAME BG BG_ALT SURFACE BORDER FG FG_DIM DIM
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
    case "$k" in NAME|WALLPAPER|''|\#*) continue ;; esac
    [[ "$v" =~ ^[0-9a-fA-F]{6}$ ]] || bad "$(basename "$t"): $k='$v' is not 6 bare hex digits"
  done < "$t"
done

# The pin omarchy-theme-bg-fetch downloads wallpapers from; --network below
# checks that it resolves.
if grep -qE '^OMARCHY_REPO=https://' config/themes/omarchy.ref &&
   grep -qE '^OMARCHY_REF=[0-9a-f]{40}$' config/themes/omarchy.ref; then
  ok "omarchy.ref pins a repo and a full commit"
else
  bad "config/themes/omarchy.ref needs OMARCHY_REPO=https://... and a 40-hex OMARCHY_REF"
fi

# ---------------------------------------------------------- theme backgrounds
# Run the real theme and background commands against a throwaway install with
# small generated wallpapers, the way 05-install.sh lays it out. Nothing touches
# the running session: HYPRLAND_INSTANCE_SIGNATURE is unset and every XDG dir
# points into the sandbox.
head_ "theme backgrounds"
if command -v convert >/dev/null || command -v magick >/dev/null; then
  im=convert idf=identify
  if command -v magick >/dev/null; then im=magick idf="magick identify"; fi
  sb=$(mktemp -d)
  share="$sb/share/omarchy-ubuntu"
  mkdir -p "$share/templates" "$sb/stub"
  cp -r config/bin "$share/bin"; cp -r config/themes "$share/themes"
  cp config/wofi/style.css.in "$share/templates/wofi-style.css.in"
  for t in nord tokyo-night; do
    mkdir -p "$share/omarchy/$t/backgrounds"
    for f in 1-first.webp 2-second.jpg 0-zeroth.png; do
      "$im" -size 64x36 xc:'#336699' "$share/omarchy/$t/backgrounds/$f"
    done
    "$im" -size 64x36 xc:'#993366' "$share/omarchy/$t/preview.png"
  done
  # A stub wofi: records its input and picks line $WOFI_PICK.
  cat > "$sb/stub/wofi" <<EOF
#!/usr/bin/env bash
cat > "$sb/wofi.in"
sed -n "\${WOFI_PICK:-1}p" "$sb/wofi.in"
EOF
  chmod +x "$sb/stub/wofi"
  run() {
    env -u HYPRLAND_INSTANCE_SIGNATURE PATH="$sb/stub:$PATH" HOME="$sb/home" \
      XDG_CONFIG_HOME="$sb/config" XDG_STATE_HOME="$sb/state" XDG_CACHE_HOME="$sb/cache" \
      OMARCHY_WALLPAPER_SIZE=320x180 "$@"
  }
  bgnow() { basename "$(readlink "$sb/state/omarchy-ubuntu/background" 2>/dev/null)"; }
  B="$share/bin"
  wall="$sb/config/omarchy-ubuntu/wallpaper.png"

  run "$B/omarchy-theme-set" nord >/dev/null 2>&1
  [[ "$(bgnow)" == 0-zeroth.png ]] && ok "theme-set picks the theme's first background" \
    || bad "theme-set chose '$(bgnow)', expected 0-zeroth.png"
  # shellcheck disable=SC2086  # $idf is one or two words, deliberately split
  [[ "$($idf -format '%wx%h' "$wall" 2>/dev/null)" == 320x180 ]] \
    && ok "wallpaper.png is cover-scaled to the screen size" || bad "wallpaper.png has the wrong size"
  run "$B/omarchy-theme-bg-next" >/dev/null 2>&1
  [[ "$(bgnow)" == 1-first.webp ]] && ok "bg-next advances" || bad "bg-next went to '$(bgnow)'"
  run "$B/omarchy-theme-set" nord >/dev/null 2>&1
  [[ "$(bgnow)" == 1-first.webp ]] && ok "re-applying a theme keeps the picked background" \
    || bad "re-applying nord reset the background to '$(bgnow)'"
  run "$B/omarchy-theme-bg-next" >/dev/null 2>&1; run "$B/omarchy-theme-bg-next" >/dev/null 2>&1
  [[ "$(bgnow)" == 0-zeroth.png ]] && ok "bg-next wraps around" || bad "bg-next did not wrap: '$(bgnow)'"
  mkdir -p "$sb/config/omarchy-ubuntu/backgrounds/nord"
  "$im" -size 64x36 xc:red "$sb/config/omarchy-ubuntu/backgrounds/nord/mine.png"
  [[ "$(run "$B/omarchy-theme-bg-list" nord | head -1 | xargs basename)" == mine.png ]] \
    && ok "your backgrounds come before Omarchy's" || bad "user backgrounds are not listed first"
  run "$B/omarchy-theme-set" gruvbox >/dev/null 2>&1
  [[ ! -e "$sb/state/omarchy-ubuntu/background" && -s "$wall" ]] \
    && ok "a theme with no images gets a generated wallpaper" || bad "no-image theme did not fall back to a gradient"
  run "$B/omarchy-theme-bg-next" >/dev/null 2>&1 && bad "bg-next succeeded with no backgrounds" \
    || ok "bg-next fails cleanly with no backgrounds"

  out=$(run env WOFI_PICK=3 "$B/omarchy-theme-menu" 2>&1)
  picked=$(sed -n 3p "$sb/wofi.in" | sed 's/.*text:...//')
  [[ "$(cat "$sb/state/omarchy-ubuntu/theme")" != gruvbox && -n "$picked" ]] \
    && ok "theme menu applies the chosen line ($picked)" || bad "theme menu did not apply its pick: $out"
  n_img=$(grep -c '^img:' "$sb/wofi.in"); n_all=$(wc -l < "$sb/wofi.in")
  (( n_all == $(ls config/themes/*.env | wc -l) )) && ok "theme menu lists every palette ($n_all)" \
    || bad "theme menu lists $n_all of $(ls config/themes/*.env | wc -l) palettes"
  grep -q '^img:[^:]*/thumbs/[0-9a-f]*\.png:text:' "$sb/wofi.in" \
    && ok "theme menu shows cached thumbnails ($n_img with a preview)" || bad "theme menu lines have no thumbnails"
  run "$B/omarchy-theme-set" tokyo-night >/dev/null 2>&1
  run env WOFI_PICK=2 "$B/omarchy-theme-bg-menu" >/dev/null 2>&1
  [[ "$(bgnow)" == 1-first.webp ]] && ok "background menu applies the chosen image" \
    || bad "background menu set '$(bgnow)', expected 1-first.webp"
  grep -q 'text:.*Zeroth$' "$sb/wofi.in" && ok "background labels drop the number and extension" \
    || bad "background labels are not prettified"
  rm -rf "$sb"
else
  nope "ImageMagick not installed; background pipeline not exercised"
fi

# ----------------------------------------------------------- terminal themes
# Ghostty's theme is rendered from omarchy-theme-colors on every switch, so every
# palette must resolve to all 16 ANSI colours plus the five UI ones. Omarchy's
# colors.toml files are copies (tools/import-omarchy-colors.sh): each must belong
# to a palette here.
head_ "terminal themes"
GHOSTTY_KEYS=(background foreground bright_foreground selection_background selection_foreground
              color0 color1 color2 color3 color4 color5 color6 color7
              color8 color9 color10 color11 color12 color13 color14 color15)
n_ok=0
for t in config/themes/*.env; do
  name=$(basename "$t" .env)
  resolved=$(config/bin/omarchy-theme-colors "$name" 2>&1) || { bad "$name: omarchy-theme-colors failed: $resolved"; continue; }
  miss=()
  for k in "${GHOSTTY_KEYS[@]}"; do
    grep -qE "^$k #[0-9a-f]{6}$" <<<"$resolved" || miss+=("$k")
  done
  if ((${#miss[@]} == 0)); then n_ok=$((n_ok + 1)); else bad "$name resolves no colour for: ${miss[*]}"; fi
done
(( n_ok == $(ls config/themes/*.env | wc -l) )) && ok "all $n_ok palettes resolve every Ghostty colour"
for c in config/themes/colors/*.toml; do
  [[ -r "config/themes/$(basename "$c" .toml).env" ]] || bad "$(basename "$c") has no palette"
done
ok "$(ls config/themes/colors/*.toml | wc -l) Omarchy colors.toml copies, each with a palette"

if command -v ghostty >/dev/null; then
  sb=$(mktemp -d)
  share="$sb/share/omarchy-ubuntu"
  mkdir -p "$share/templates"
  cp -r config/bin "$share/bin"; cp -r config/themes "$share/themes"
  cp config/wofi/style.css.in "$share/templates/wofi-style.css.in"
  n_valid=0
  for t in config/themes/*.env; do
    name=$(basename "$t" .env)
    env -u HYPRLAND_INSTANCE_SIGNATURE HOME="$sb/home" XDG_CONFIG_HOME="$sb/config" \
      XDG_STATE_HOME="$sb/state" XDG_CACHE_HOME="$sb/cache" OMARCHY_WALLPAPER_SIZE=64x36 \
      "$share/bin/omarchy-theme-set" "$name" >/dev/null 2>&1
    # Validating the main config too proves `theme = omarchy-ubuntu` resolves:
    # an unknown theme name fails +validate-config.
    if out=$(ghostty +validate-config --config-file="$sb/config/ghostty/themes/omarchy-ubuntu" 2>&1) &&
       out2=$(XDG_CONFIG_HOME="$sb/config" ghostty +validate-config 2>&1) &&
       [[ -z "$out$out2" ]]; then
      n_valid=$((n_valid + 1))
    else
      bad "$name: ghostty rejects the rendered theme: $out $out2"
    fi
  done
  (( n_valid == $(ls config/themes/*.env | wc -l) )) && ok "ghostty +validate-config accepts all $n_valid rendered themes"
  rm -rf "$sb"
else
  nope "ghostty not installed; rendered themes not validated"
fi

# hyprpaper 0.8 ignores pre-0.8 lines WITHOUT an error and shows nothing, so the
# parse is no guard; check the syntax itself (docs/GOTCHAS.md).
head_ "hyprpaper config"
if grep -qE '^[[:space:]]*(preload[[:space:]]*=|wallpaper[[:space:]]*=)' config/hypr/hyprpaper.conf; then
  bad "hyprpaper.conf uses pre-0.8 preload=/wallpaper= lines, which 0.8 silently ignores"
elif grep -qE '^[[:space:]]*wallpaper[[:space:]]*\{' config/hypr/hyprpaper.conf &&
     grep -qE '^[[:space:]]*path[[:space:]]*=[[:space:]]*~/\.config/omarchy-ubuntu/wallpaper\.png' config/hypr/hyprpaper.conf; then
  ok "hyprpaper.conf uses a 0.8 wallpaper { } block on the rendered wallpaper.png"
else
  bad "hyprpaper.conf has no wallpaper { path = ~/.config/omarchy-ubuntu/wallpaper.png } block"
fi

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

  head_ "omarchy pin (wallpapers, colours)"
  # shellcheck source=/dev/null
  source config/themes/omarchy.ref
  pin=$(mktemp -d)
  # A named remote, so `git show` can lazily fetch the few blobs read below.
  if git -C "$pin" init -q && git -C "$pin" remote add origin "$OMARCHY_REPO" &&
     git -C "$pin" fetch -q --depth 1 --filter=blob:none origin "$OMARCHY_REF" 2>/dev/null; then
    ok "${OMARCHY_REF:0:7} resolves in $OMARCHY_REPO"
    upstream=$(git -C "$pin" ls-tree -d --name-only FETCH_HEAD themes/ | sed 's#themes/##')
    local_only=()
    for t in config/themes/*.env; do
      name=$(basename "$t" .env)
      if grep -qx "$name" <<<"$upstream"; then
        git -C "$pin" ls-tree --name-only FETCH_HEAD "themes/$name/" | grep -q '/backgrounds$' \
          || bad "$name has no backgrounds/ upstream at ${OMARCHY_REF:0:7}"
      else
        local_only+=("$name")
      fi
    done
    ok "$(wc -l <<<"$upstream") upstream themes; local-only palettes: ${local_only[*]:-none}"
    while read -r name; do
      [[ -r "config/themes/$name.env" ]] || bad "upstream theme '$name' has no palette here"
    done <<<"$upstream"

    # The colors.toml copies must be byte-identical to the pin, and our resolver
    # must agree with Omarchy's own (bin/omarchy-theme-color) on every colour.
    git -C "$pin" show FETCH_HEAD:bin/omarchy-theme-color > "$pin/omarchy-theme-color" 2>/dev/null
    drift=() differ=()
    for c in config/themes/colors/*.toml; do
      name=$(basename "$c" .toml)
      cmp -s "$c" <(git -C "$pin" show "FETCH_HEAD:themes/$name/colors.toml" 2>/dev/null) || drift+=("$name")
      if ! diff -q <(bash "$pin/omarchy-theme-color" --file "$c" --all 2>/dev/null |
                       awk -F'\t' '$2 ~ /^#[0-9a-fA-F]{6}$/ || $1 == "mode" || $1 == "theme_type" { print $1, tolower($2) }' |
                       LC_ALL=C sort) \
                   <(config/bin/omarchy-theme-colors "$name") >/dev/null; then
        differ+=("$name")
      fi
    done
    if ((${#drift[@]} == 0)); then ok "colors.toml copies match ${OMARCHY_REF:0:7}"
    else bad "colors.toml differs from ${OMARCHY_REF:0:7} for: ${drift[*]} (run tools/import-omarchy-colors.sh)"; fi
    if ((${#differ[@]} == 0)); then ok "omarchy-theme-colors matches Omarchy's resolver for all $(ls config/themes/colors/*.toml | wc -l) themes"
    else bad "omarchy-theme-colors disagrees with Omarchy's resolver for: ${differ[*]}"; fi
  else
    bad "cannot fetch ${OMARCHY_REF:0:7} from $OMARCHY_REPO"
  fi
  rm -rf "$pin"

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
