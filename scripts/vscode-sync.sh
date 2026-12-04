#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

EXTENSIONS=()
FAILED_EXTENSION_OPERATIONS=()
while IFS= read -r extension; do
  EXTENSIONS+=("$extension")
done < <(bash "$script_dir/brewfile-entries.sh" vscode)
if [[ ${#EXTENSIONS[@]} -eq 0 ]]; then
  echo "No VS Code extensions found in the Brewfile." >&2
  exit 1
fi

sync_editor() {
  local editor="$1"
  local extension
  local installed_extensions=()
  local installed_data

  command -v "$editor" >/dev/null 2>&1 || return

  # Some editor names resolve to unrelated CLI stubs that reject extension
  # operations; treat those as absent instead of erroring per call.
  if ! "$editor" --version >/dev/null 2>&1; then
    echo "Skipping $editor: not a functional editor CLI (no --version support)." >&2
    return
  fi

  installed_data="$("$editor" --list-extensions)"
  while IFS= read -r extension; do
    [[ -n "$extension" ]] || continue
    installed_extensions+=("$extension")
  done <<<"$installed_data"

  for extension in "${EXTENSIONS[@]}"; do
    if ! grep -Fqx -- "$extension" < <(printf '%s\n' "${installed_extensions[@]}"); then
      if ! "$editor" --install-extension "$extension"; then
        FAILED_EXTENSION_OPERATIONS+=("$editor install $extension")
      fi
    fi
  done

  for extension in "${installed_extensions[@]}"; do
    if ! grep -Fqx -- "$extension" < <(printf '%s\n' "${EXTENSIONS[@]}"); then
      if ! "$editor" --uninstall-extension "$extension"; then
        FAILED_EXTENSION_OPERATIONS+=("$editor uninstall $extension")
      fi
    fi
  done
}

sync_editor code
sync_editor code-insiders
sync_editor cursor

if [[ ${#FAILED_EXTENSION_OPERATIONS[@]} -gt 0 ]]; then
  echo "Extension operations failed:" >&2
  printf '  %s\n' "${FAILED_EXTENSION_OPERATIONS[@]}" >&2
  exit 1
fi
