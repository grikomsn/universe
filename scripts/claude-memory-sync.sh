#!/usr/bin/env bash

set -euo pipefail

# Three-way sync for Claude auto-memories. The canonical store is
# ~/.claude/memories/<project>; every profile's projects/<project>/memory is a
# symlink into it, so ~/.claude, ~/.claude_wayfindr and ~/.claude_pass share
# one copy per project (same pattern as skills-link.sh).
#
# For memory dirs that are still real directories (a profile learned things
# before its project was adopted), this moves the files into the canonical
# store — never overwriting existing files — and replaces the dir with a
# symlink. Then it links every canonical project into every profile. Empty
# memory dirs are left alone until they hold files. Conflicts are reported,
# never clobbered. Idempotent — safe to re-run.
#
# Usage: claude-memory-sync.sh [CONFIG_DIR...]   (default: ~/.claude + ~/.claude_*/)

canonical="$HOME/.claude/memories"

targets=("$HOME/.claude")
if [[ $# -gt 0 ]]; then
  targets=("$@")
else
  shopt -s nullglob
  for d in "$HOME"/.claude_*/; do
    targets+=("${d%/}")
  done
  shopt -u nullglob
fi

mkdir -p "$canonical"

has_files() {
  [[ -n "$(find "$1" -maxdepth 1 -type f -print -quit)" ]]
}

# adopt real (non-symlink) memory dirs into the canonical store
for target in "${targets[@]}"; do
  [[ -d "$target/projects" ]] || continue
  for mem in "$target/projects"/*/memory; do
    [[ -d "$mem" ]] || continue
    [[ -L "$mem" ]] && continue
    has_files "$mem" || continue
    proj="$(basename "$(dirname "$mem")")"
    dst="$canonical/$proj"
    if [[ ! -e "$dst" ]]; then
      echo "adopting $proj from $target"
      mkdir -p "$dst"
      find "$mem" -maxdepth 1 -type f -exec mv -n {} "$dst/" \;
      rmdir "$mem"
      ln -s "$dst" "$mem"
    elif diff -rq "$mem" "$dst" >/dev/null 2>&1; then
      rm -rf "$mem"
      ln -s "$dst" "$mem"
    else
      echo "conflict: $mem and $dst differ; not merged" >&2
    fi
  done
done

# link every canonical project into every profile
for target in "${targets[@]}"; do
  for proj in "$canonical"/*/; do
    [[ -d "$proj" ]] || continue
    name="$(basename "$proj")"
    memdir="$target/projects/$name/memory"
    if [[ -L "$memdir" ]]; then
      continue
    fi
    if [[ -d "$memdir" ]] && [[ -z "$(find "$memdir" -maxdepth 1 -type f -print -quit)" ]]; then
      rmdir "$memdir"
    fi
    if [[ -e "$memdir" ]]; then
      echo "conflict: $memdir exists and is not a link" >&2
      continue
    fi
    mkdir -p "$(dirname "$memdir")"
    ln -s "$canonical/$name" "$memdir"
  done
done
