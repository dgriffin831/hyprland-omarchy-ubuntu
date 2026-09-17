#!/usr/bin/env bash
# Link (or unlink) the bundled agent skill so your agent can find it.
#
#   skills/link.sh              symlink into ~/.claude/skills and ~/.config/opencode/skill
#   skills/link.sh --unlink     remove those symlinks
#   skills/link.sh --dest DIR   link into a specific skills directory instead
#
# A symlink rather than a copy: the skill then tracks the repo, so a `git pull`
# updates it and there is only ever one source of truth.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
SKILL_NAME=hyprland-omarchy-ubuntu
SRC="$HERE/$SKILL_NAME"

[[ -f "$SRC/SKILL.md" ]] || { echo "missing $SRC/SKILL.md" >&2; exit 1; }

UNLINK=false
DESTS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --unlink) UNLINK=true; shift ;;
    --dest)   DESTS+=("${2:?--dest needs a directory}"); shift 2 ;;
    -h|--help) awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$(readlink -f "$0")"; exit 0 ;;
    *) echo "link.sh: unknown option '$1'" >&2; exit 2 ;;
  esac
done

# Default targets: only ones whose parent already exists, so this does not
# scatter config directories for agents you do not use.
if ((${#DESTS[@]} == 0)); then
  for d in "$HOME/.claude/skills" "$HOME/.config/opencode/skill"; do
    [[ -d "$(dirname "$d")" ]] && DESTS+=("$d")
  done
fi

((${#DESTS[@]})) || { echo "no agent skills directory found; pass --dest DIR" >&2; exit 1; }

for dest in "${DESTS[@]}"; do
  target="$dest/$SKILL_NAME"
  if $UNLINK; then
    if [[ -L "$target" ]]; then rm -f "$target"; echo "unlinked $target"
    elif [[ -e "$target" ]]; then echo "not a symlink, left alone: $target"
    fi
    continue
  fi
  mkdir -p "$dest"
  if [[ -e "$target" && ! -L "$target" ]]; then
    echo "refusing to replace a real directory: $target" >&2
    continue
  fi
  ln -sfn "$SRC" "$target"
  echo "linked $target -> $SRC"
done
