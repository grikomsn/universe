#!/usr/bin/env bash

set -euo pipefail

# bash-link.sh - link the current bash at /usr/local/bin/bash (uses sudo).
#
# Gives settings shared between machines one absolute path to a modern bash:
# macOS's own /bin/bash is stuck at 3.2, and Homebrew's lives in a prefix that
# Linux does not have. Tools looked up by name need no link; the shell configs
# already put Homebrew first on PATH.

link="/usr/local/bin/bash"

case "$(uname -s)" in
Darwin) target="/opt/homebrew/bin/bash" ;;
Linux) target="/usr/bin/bash" ;;
*)
  echo "unsupported platform: $(uname -s)" >&2
  exit 1
  ;;
esac

# On Intel Macs Homebrew's own prefix is /usr/local, so it owns this path.
if [[ "$(uname -s)" == "Darwin" && -x /usr/local/bin/brew && ! -x /opt/homebrew/bin/brew ]]; then
  target="$link"
fi

if [[ ! -x "$target" ]]; then
  echo "bash not found at $target; install it first" >&2
  exit 1
fi

if [[ "$link" == "$target" || "$(readlink "$link" 2>/dev/null || true)" == "$target" ]]; then
  echo "ok: $link"
  exit 0
fi

if [[ -e "$link" || -L "$link" ]]; then
  echo "$link already exists and is not a link to $target; leaving it alone" >&2
  exit 1
fi

sudo mkdir -p "$(dirname "$link")"
sudo ln -s "$target" "$link"
echo "linked: $link -> $target"
