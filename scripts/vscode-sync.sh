#!/usr/bin/env bash

set -euo pipefail

# vscode-sync.sh - make each editor's extensions match the Brewfile's `vscode`
# entries: install missing ones, uninstall extra ones. With --check, only
# print the differences.
#
# Usage: vscode-sync.sh [--check] [EDITOR...]
# Without EDITOR, covers whichever of code, code-insiders and cursor exist.

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

check=0
if [[ "${1:-}" == "--check" ]]; then
  check=1
  shift
fi

case "${1:-}" in
-*)
  echo "Usage: $0 [--check] [EDITOR...]" >&2
  exit 2
  ;;
esac

if (($#)); then
  for editor in "$@"; do
    command -v "$editor" >/dev/null 2>&1 || {
      echo "$editor is not installed." >&2
      exit 1
    }
  done
else
  set -- code code-insiders cursor
fi

wanted="$(bash "$script_dir/brewfile-entries.sh" vscode | sort)"
if [[ -z "$wanted" ]]; then
  echo "No VS Code extensions found in the Brewfile." >&2
  exit 1
fi

failed=()

sync_editor() {
  local editor="$1"
  local extension extra installed missing

  command -v "$editor" >/dev/null 2>&1 || return 0

  # Some editor names resolve to unrelated CLI stubs that reject extension
  # operations; treat those as absent instead of erroring per call.
  if ! "$editor" --version >/dev/null 2>&1; then
    echo "Skipping $editor: not a functional editor CLI (no --version support)." >&2
    return 0
  fi

  installed="$("$editor" --list-extensions | sort)"
  missing="$(comm -23 <(printf '%s\n' "$wanted") <(printf '%s\n' "$installed"))"
  extra="$(comm -13 <(printf '%s\n' "$wanted") <(printf '%s\n' "$installed"))"

  if ((check)); then
    printf '=== %s: in the Brewfile but not installed ===\n%s\n' "$editor" "${missing:-(none)}"
    printf '=== %s: installed but not in the Brewfile ===\n%s\n' "$editor" "${extra:-(none)}"
    return 0
  fi

  # </dev/null: keep the editor CLI from eating the rest of the list.
  while IFS= read -r extension; do
    [[ -n "$extension" ]] || continue
    "$editor" --install-extension "$extension" </dev/null ||
      failed+=("$editor install $extension")
  done <<<"$missing"
  while IFS= read -r extension; do
    [[ -n "$extension" ]] || continue
    "$editor" --uninstall-extension "$extension" </dev/null ||
      failed+=("$editor uninstall $extension")
  done <<<"$extra"
}

for editor in "$@"; do
  sync_editor "$editor"
done

if ((${#failed[@]})); then
  echo "Extension operations failed:" >&2
  printf '  %s\n' "${failed[@]}" >&2
  exit 1
fi
