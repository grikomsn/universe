#!/usr/bin/env bash

set -euo pipefail

# packages.sh - install platform packages from the parity manifests.
#   Darwin: brew bundle --file=Brewfile
#   Fedora: sudo dnf install from Linuxfile
#   Debian: sudo apt-get install from Aptfile (server-sized)

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
os_name="$(uname -s)"

case "$os_name" in
Darwin)
  command -v brew >/dev/null || {
    echo "brew not found" >&2
    exit 1
  }
  brew bundle --file="$repo/Brewfile"
  ;;
Linux)
  linuxfile="$repo/Linuxfile"
  [[ -f "$linuxfile" ]] || {
    echo "no Linuxfile at $linuxfile" >&2
    exit 1
  }
  if command -v dnf >/dev/null; then
    mapfile -t packages < <(grep -vE '^\s*(#|$)' "$linuxfile")
    ((${#packages[@]} > 0)) || {
      echo "no packages listed in $linuxfile" >&2
      exit 1
    }
    # dnf5 aborts the whole transaction on a single unknown name;
    # --skip-unavailable installs the resolvable ones and reports the rest.
    if ! sudo dnf install -y --skip-unavailable "${packages[@]}"; then
      echo "dnf install failed" >&2
      exit 1
    fi
    for package in "${packages[@]}"; do
      if ! grep -q . < <(dnf -q repoquery "$package" 2>/dev/null); then
        echo "skipped (not in repos): $package" >&2
      fi
    done
  elif command -v apt-get >/dev/null; then
    aptfile="$repo/Aptfile"
    sudo apt-get update -q </dev/null
    # apt-get aborts on a single unknown name; install only the known ones.
    packages=()
    while IFS= read -r package; do
      if grep -q 'Candidate: [^(]' < <(apt-cache policy "$package"); then
        packages+=("$package")
      else
        echo "skipped (not in repos): $package" >&2
      fi
    done < <(grep -vE '^\s*(#|$)' "$aptfile")
    ((${#packages[@]} > 0)) || {
      echo "no installable packages listed in $aptfile" >&2
      exit 1
    }
    sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "${packages[@]}" </dev/null
    # Debian renames these binaries; restore the upstream names.
    mkdir -p "$HOME/.local/bin"
    for pair in batcat:bat fdfind:fd; do
      if [[ -x "/usr/bin/${pair%%:*}" ]]; then
        ln -sf "/usr/bin/${pair%%:*}" "$HOME/.local/bin/${pair##*:}"
      fi
    done
  else
    echo "neither dnf nor apt-get found; unsupported Linux." >&2
    exit 1
  fi
  ;;
*)
  echo "unsupported platform: $os_name" >&2
  exit 1
  ;;
esac
