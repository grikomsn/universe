#!/usr/bin/env bash

set -euo pipefail

# spotlight-exclude.sh - add noisy folders to Spotlight's privacy (exclusion)
# list with mdexclude (https://github.com/mattt/mdexclude), installing it via
# Homebrew if missing. Targets are code checkouts, SDKs, and Electron/Chromium
# app data that only pollute search results. Folders that don't exist on this
# machine are skipped; already-excluded ones are left as-is. Idempotent — safe
# to re-run.
#
# Hidden folders (~/.cache, ~/.npm, ...), ~/Library/Caches, ~/Library/Developer
# and /opt/homebrew are already skipped by Spotlight, so they aren't listed.
# Keep Mail, iCloud Drive (~/Library/Mobile Documents) and Office containers
# indexed: those features rely on Spotlight.
#
# Usage: spotlight-exclude.sh [EXTRA_PATH...]

[[ "$(uname -s)" == "Darwin" ]] || {
  echo "macOS only" >&2
  exit 1
}

if ! command -v mdexclude >/dev/null 2>&1; then
  command -v brew >/dev/null 2>&1 || {
    echo "mdexclude missing and Homebrew not found" >&2
    exit 1
  }
  brew install mattt/tap/mdexclude
fi

app_support="$HOME/Library/Application Support"

paths=(
  "$HOME/Projects"
  "$HOME/Workspace"
  "$HOME/Temporary"
  "/Library/Developer"
  "$app_support/Claude"
  "$app_support/Code"
  "$app_support/Code - Insiders"
  "$app_support/Codex"
  "$app_support/JetBrains"
  "$app_support/Logi"
  "$app_support/Steam"
  "$app_support/ai.opencode.desktop"
  "$app_support/app.yaak.desktop"
  "$app_support/com.ardia.browser"
  "$app_support/com.tinyapp.DBngin"
  "$app_support/discord"
  "$app_support/t3code"
  "$app_support/t3code-v2"
  "$app_support/zoom.us"
  "$HOME/Library/WebKit/com.ardia.browser"
  "$@"
)

failed=0
for path in "${paths[@]}"; do
  if [[ ! -d "$path" ]]; then
    echo "skip (missing): $path"
    continue
  fi
  mdexclude add "$path" || failed=1
done

exit "$failed"
