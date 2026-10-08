#!/usr/bin/env bash
# Copy every Omarchy theme's colors.toml into config/themes/colors/<theme>.toml,
# at the commit pinned in config/themes/omarchy.ref.
#
# colors.toml is Omarchy's canonical palette: the full 16-colour ANSI set,
# cursor and selection, beyond the 14 UI colours a .env palette carries.
# omarchy-theme-colors resolves it the way Omarchy does, and the terminal theme
# is rendered from the result. Only themes this repo has a palette for are
# copied. Re-run after bumping the pin; tools/verify.sh --network flags drift.
#
# Usage: tools/import-omarchy-colors.sh
set -euo pipefail

REPO="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
THEMES="$REPO/config/themes"
OUT="$THEMES/colors"

# shellcheck source=/dev/null
source "$THEMES/omarchy.ref"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git init -q "$tmp"
git -C "$tmp" remote add origin "$OMARCHY_REPO"
git -C "$tmp" sparse-checkout set --no-cone '/themes/*/colors.toml' '/LICENSE'
git -C "$tmp" fetch -q --depth 1 --filter=blob:none origin "$OMARCHY_REF"
git -C "$tmp" checkout -q FETCH_HEAD

rm -rf "$OUT"
mkdir -p "$OUT"
n=0
for env in "$THEMES"/*.env; do
  name=$(basename "$env" .env)
  src="$tmp/themes/$name/colors.toml"
  [[ -f "$src" ]] || continue
  cp "$src" "$OUT/$name.toml"
  n=$((n + 1))
done

{
  printf '# Omarchy theme colours\n\n'
  printf "Each \`<theme>.toml\` is that theme's \`themes/<theme>/colors.toml\` from\n"
  printf '[Omarchy](%s) at commit `%s`, copied by\n' "${OMARCHY_REPO%.git}" "$OMARCHY_REF"
  printf '`tools/import-omarchy-colors.sh`. Do not edit them here; change the pin in\n'
  printf '`../omarchy.ref` and re-run the importer. Used under the MIT license:\n\n```\n'
  cat "$tmp/LICENSE"
  printf '```\n'
} > "$OUT/README.md"

echo "import-omarchy-colors: $n themes from ${OMARCHY_REF:0:7} into ${OUT#"$REPO"/}"
