#!/usr/bin/env bash

set -euo pipefail

# npm-globals-install.sh - `npm install --global` with the install scripts our
# Npmfile packages need. npm 12 blocks dependency install scripts by default;
# the allowed ones link their native binary in postinstall. Shared by
# globals.sh, node-update-globals.fish and npm-globals-restore.fish.
#
# Usage: npm-globals-install.sh PACKAGE...

exec npm install --global --allow-scripts=agent-browser,agent-desktop "$@"
