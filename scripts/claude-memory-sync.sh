#!/usr/bin/env bash

set -euo pipefail

# Keeps Claude auto-memories in one canonical store, ~/.claude/memories/<project>,
# with every ~/.claude/projects/<project>/memory a symlink into it. The store is
# what claude-memory-sync-peers.py syncs across fleet machines.
#
# A memory dir that is still a real directory (Claude created it before this
# script ran) has its files moved into the store, never overwriting existing
# files, and is replaced by a symlink. Then every canonical project is linked
# into ~/.claude/projects. Empty memory dirs are left alone until they hold
# files. Conflicts are reported, never clobbered. Idempotent — safe to re-run.
#
# Usage: claude-memory-sync.sh

claude="$HOME/.claude"
canonical="$claude/memories"

mkdir -p "$canonical"

has_files() {
  [[ -n "$(find "$1" -maxdepth 1 -type f -print -quit)" ]]
}

# adopt real (non-symlink) memory dirs into the canonical store
if [[ -d "$claude/projects" ]]; then
  for mem in "$claude/projects"/*/memory; do
    [[ -d "$mem" ]] || continue
    [[ -L "$mem" ]] && continue
    has_files "$mem" || continue
    proj="$(basename "$(dirname "$mem")")"
    dst="$canonical/$proj"
    if [[ ! -e "$dst" ]]; then
      echo "adopting $proj"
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
fi

# link every canonical project into ~/.claude/projects
for proj in "$canonical"/*/; do
  [[ -d "$proj" ]] || continue
  name="$(basename "$proj")"
  memdir="$claude/projects/$name/memory"
  [[ -L "$memdir" ]] && continue
  if [[ -d "$memdir" ]] && ! has_files "$memdir"; then
    rmdir "$memdir"
  fi
  if [[ -e "$memdir" ]]; then
    echo "conflict: $memdir exists and is not a link" >&2
    continue
  fi
  mkdir -p "$(dirname "$memdir")"
  ln -s "$canonical/$name" "$memdir"
done

# drop links whose canonical project was deleted (e.g. by a peer sync)
if [[ -d "$claude/projects" ]]; then
  for mem in "$claude/projects"/*/memory; do
    if [[ -L "$mem" && ! -e "$mem" ]]; then
      echo "removing dangling $mem"
      rm "$mem"
    fi
  done
fi
