#!/usr/bin/env bash

set -euo pipefail

# globals.sh - idempotent cross-platform language-toolchain globals, read from
# the Brewfile's `go` and `uv` entries, plus the Npmfile, Bunfile, Composerfile,
# Ghfile, pecl extensions, and fvm on Linux. Unlike `brew bundle`, this also
# upgrades already-installed globals and runs on Linux.

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

run_step() {
  local name="$1"
  shift
  echo "== $name"
  "$@" || echo "warn: $name step failed; continuing" >&2
}

entries() {
  bash "$script_dir/brewfile-entries.sh" "$1"
}

# Package names from a repo-root manifest (Npmfile, Bunfile, ...), skipping
# comments and blank lines.
manifest() {
  grep -vE '^[[:space:]]*(#|$)' "$script_dir/../$1"
}

# bootstrap runs in a non-login bash that never sourced ~/.profile; match its
# GOPATH so go tools don't land in the unused default ~/go.
export GOPATH="${GOPATH:-$HOME/.go}"

# --- node (fnm) ---
# Install globals into an fnm-managed node: a distro node (e.g. Fedora's
# /usr/bin/npm) has a root-owned global prefix, so `npm -g` would fail.
for fnm_dir in "$HOME/.local/share/fnm" "$HOME/Library/Application Support/fnm" "$HOME/.fnm"; do
  [[ -x "$fnm_dir/fnm" ]] && PATH="$fnm_dir:$PATH"
done
if command -v fnm >/dev/null; then
  run_step "fnm lts" fnm install --lts
  run_step "fnm default" fnm default lts-latest
  eval "$(fnm env --shell bash)"
fi

# --- npm globals (Npmfile) ---
if command -v npm >/dev/null; then
  npm_pkgs=()
  while IFS= read -r pkg; do
    npm_pkgs+=("$pkg@latest")
  done < <(manifest Npmfile)
  # npm 12 blocks dependency install scripts by default; these packages need
  # their postinstall to link the native binary.
  run_step "npm globals" npm install -g --allow-scripts=agent-browser,agent-desktop "${npm_pkgs[@]}"
  # agent-browser drives its own Chrome for Testing; fetch it if missing. On
  # Linux, --with-deps also installs Chrome's system libraries/fonts via sudo.
  if command -v agent-browser >/dev/null; then
    agent_browser_args=(install)
    [[ "$(uname -s)" == "Linux" ]] && agent_browser_args+=(--with-deps)
    run_step "agent-browser chrome" agent-browser "${agent_browser_args[@]}"
  fi
else
  echo "npm not found; skipping npm globals" >&2
fi

# --- bun globals (Bunfile; brew bundle cannot express them) ---
[[ -x "$HOME/.bun/bin/bun" ]] && PATH="$HOME/.bun/bin:$PATH"
if command -v bun >/dev/null; then
  bun_pkgs=()
  while IFS= read -r pkg; do
    bun_pkgs+=("$pkg@latest")
  done < <(manifest Bunfile)
  run_step "bun globals" bun install --global "${bun_pkgs[@]}"
else
  echo "bun not found; skipping bun globals" >&2
fi

# --- go tools ---
if command -v go >/dev/null; then
  # off (not the default "local") also stops on-disk counter collection; do it
  # before go install so those builds aren't counted. Needs go >= 1.23.
  run_step "go telemetry off" go telemetry off
  while IFS= read -r pkg; do
    # auto: distro Go (e.g. Fedora's GOTOOLCHAIN=local) may be older than
    # what @latest tools require; let go fetch the toolchain it needs.
    run_step "go $pkg" env GOTOOLCHAIN=auto go install "$pkg@latest"
  done < <(entries go)
else
  echo "go not found; skipping go tools" >&2
fi

# --- php: pecl extensions + composer globals (Composerfile) ---
# Homebrew's php@8.5 is keg-only, and `composer` depends on the newer core php
# (8.6, which pcov 1.0.12 can't build against); put 8.5 first so php, pecl and
# composer (an `env php` script) all use it. Keep in sync with the Brewfile's
# php@ entry and the shell profiles.
brew_prefix="${HOMEBREW_PREFIX:-/opt/homebrew}"
brew_php_bin="$brew_prefix/opt/php@8.5/bin"
[[ -x "$brew_php_bin/php" ]] && PATH="$brew_php_bin:$PATH"

# Homebrew only: Fedora ships these as php-pecl-* packages (Linuxfile), and
# pecl there would need root. pcov: fast coverage driver for Pest/PHPUnit.
pecl_extensions=(pcov)
pecl_install() {
  # Homebrew's PHP headers include pcre2.h without adding its include path.
  printf '\n' | CPPFLAGS="-I$brew_prefix/opt/pcre2/include" pecl install "$1"
}
if [[ -x "$brew_php_bin/pecl" ]]; then
  for extension in "${pecl_extensions[@]}"; do
    if php -r "exit(extension_loaded('$extension') ? 0 : 1);"; then
      echo "== pecl $extension (already loaded)"
    else
      run_step "pecl $extension" pecl_install "$extension"
    fi
  done
fi

if command -v composer >/dev/null; then
  composer_pkgs=()
  while IFS= read -r pkg; do
    composer_pkgs+=("$pkg")
  done < <(manifest Composerfile)
  run_step "composer globals" composer global require --no-interaction "${composer_pkgs[@]}"
else
  echo "composer not found; skipping composer globals" >&2
fi

# --- fvm (Linux; macOS gets it from the Brewfile) ---
# Fedora doesn't package fvm, so install the pinned release binary into
# ~/.local/bin (already on PATH). Bump the version and every hash together;
# hashes are the release assets' sha256 digests on GitHub.
fvm_version="4.3.2"
install_fvm() {
  local arch sha asset tmp status
  case "$(uname -m)" in
  x86_64) arch=x64 sha=17dfced05f5b0cb32398dadd0691acc2bc458e8c4b0045a781cd5aa6c85f6ecb ;;
  aarch64) arch=arm64 sha=df05c7682eeac21b08939e7be131687dc3d54fd5575b5e4bca931717ddeb0a01 ;;
  *)
    echo "no fvm build for $(uname -m)" >&2
    return 1
    ;;
  esac
  asset="fvm-$fvm_version-linux-$arch.tar.gz"
  tmp="$(mktemp -d)"
  curl -fsSL -o "$tmp/$asset" "https://github.com/btwld/fvm/releases/download/$fvm_version/$asset" &&
    echo "$sha  $tmp/$asset" | sha256sum -c --quiet &&
    tar xzf "$tmp/$asset" -C "$tmp" &&
    mkdir -p "$HOME/.local/bin" &&
    install -m 755 "$tmp/fvm/fvm" "$HOME/.local/bin/fvm"
  status=$?
  rm -rf "$tmp"
  return "$status"
}
if [[ "$(uname -s)" == "Linux" ]]; then
  if [[ "$(fvm --version 2>/dev/null)" == "$fvm_version" ]]; then
    echo "== fvm $fvm_version (already installed)"
  else
    run_step "fvm $fvm_version" install_fvm
  fi
fi

# --- uv tools ---
# marker-pdf[full] pulls CUDA/cuDNN wheels (~10 GB) on Linux; on GPU-less
# headless boxes consider skipping it: SKIP_MARKER_PDF=1 bash globals.sh
[[ -x "$HOME/.local/bin/uv" ]] && PATH="$HOME/.local/bin:$PATH"
if command -v uv >/dev/null; then
  # install.sh installs uv once with the standalone installer, and nothing else
  # updates it; an old uv only knows old Python releases to install.
  run_step "uv self update" uv self update
  while IFS= read -r pkg; do
    if [[ "$pkg" == marker-pdf* && "${SKIP_MARKER_PDF:-0}" == "1" ]]; then
      echo "== uv $pkg skipped (SKIP_MARKER_PDF=1)"
      continue
    fi
    run_step "uv $pkg" uv tool install --upgrade "$pkg"
  done < <(entries uv)
else
  echo "uv not found; skipping uv tools" >&2
fi

# --- gh extensions (Ghfile; brew bundle cannot express them) ---
if command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
  installed_extensions="$(gh extension list 2>/dev/null || true)"
  while IFS= read -r extension; do
    if [[ "$installed_extensions" == *"$extension"* ]]; then
      run_step "gh $extension" gh extension upgrade "${extension#*/gh-}"
    else
      run_step "gh $extension" gh extension install "$extension"
    fi
  done < <(manifest Ghfile)
else
  echo "gh not found or not logged in; skipping gh extensions" >&2
fi
