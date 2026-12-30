export ADBLOCK=1
export ASTRO_TELEMETRY_DISABLED=1
export CARGO_NET_GIT_FETCH_WITH_CLI=true
export CHECKPOINT_DISABLE=1
export DISABLE_OPENCOLLECTIVE=1
export DO_NOT_TRACK=1
export DOTNET_CLI_TELEMETRY_OPTOUT=1
export EXPO_NO_TELEMETRY=1
export GATSBY_TELEMETRY_DISABLED=1
export GH_TELEMETRY=false
export HOMEBREW_NO_ANALYTICS=1
export HOMEBREW_NO_ENV_HINTS=1
export LANG="en_US.UTF-8"
export LC_ALL="en_US.UTF-8"
export NEXT_TELEMETRY_DISABLED=1
export NUXT_TELEMETRY_DISABLED=1
export PRISMA_DISABLE_TELEMETRY=1
export T3CODE_OTEL_SDK_DISABLED=true
export T3CODE_TELEMETRY_ENABLED=false
export WRANGLER_SEND_METRICS=false

# System ssh-agent. macOS: launchd already sets SSH_AUTH_SOCK. Linux: ssh
# logins miss the systemd user environment, so look for GNOME's gcr-ssh-agent,
# then OpenSSH's ssh-agent.socket user unit.
if [ ! -S "${SSH_AUTH_SOCK:-}" ] && [ -n "${XDG_RUNTIME_DIR:-}" ]; then
  for ssh_auth_sock in "$XDG_RUNTIME_DIR/gcr/ssh" "$XDG_RUNTIME_DIR/ssh-agent.socket"; do
    if [ -S "$ssh_auth_sock" ]; then
      export SSH_AUTH_SOCK="$ssh_auth_sock"
      break
    fi
  done
  unset ssh_auth_sock
fi

# Put a directory in front, unless it already comes before /usr/bin. macOS
# login shells run path_helper, which moves everything else behind the system
# directories, so an entry that is merely present may still be shadowed.
path_prepend() {
  [ -d "$1" ] || return 0
  if [ -z "${PATH:-}" ]; then
    PATH="$1"
    return
  fi
  path_rest=":$PATH:"
  case "${path_rest%%:/usr/bin:*}:" in
    *":$1:"*)
      unset path_rest
      return 0
      ;;
  esac
  while :; do
    case "$path_rest" in
      *":$1:"*) path_rest="${path_rest%%":$1:"*}:${path_rest#*":$1:"}" ;;
      *) break ;;
    esac
  done
  path_rest="${path_rest#:}"
  PATH="$1:${path_rest%:}"
  unset path_rest
}

path_prepend "/usr/local/sbin"
path_prepend "/usr/local/bin"
path_prepend "$HOME/.local/bin"

if [ -x /opt/homebrew/bin/brew ]; then
  export HOMEBREW_PREFIX="/opt/homebrew"
elif [ -x /usr/local/bin/brew ]; then
  export HOMEBREW_PREFIX="/usr/local"
elif [ -x /home/linuxbrew/.linuxbrew/bin/brew ]; then
  export HOMEBREW_PREFIX="/home/linuxbrew/.linuxbrew"
fi

if [ -n "${HOMEBREW_PREFIX:-}" ]; then
  path_prepend "$HOMEBREW_PREFIX/bin"
  path_prepend "$HOMEBREW_PREFIX/sbin"
  path_prepend "$HOMEBREW_PREFIX/opt/curl/bin"
  path_prepend "$HOMEBREW_PREFIX/opt/dotnet/libexec"
  # Keg-only php@8.5 ahead of the newer core php that composer depends on, so
  # php, pecl and composer (an `env php` script) use it. Keep in sync with the
  # Brewfile; .zprofile re-applies this after `brew shellenv`.
  path_prepend "$HOMEBREW_PREFIX/opt/php@8.5/bin"
  path_prepend "$HOMEBREW_PREFIX/opt/php@8.5/sbin"
fi

# composer globals (COMPOSER_HOME defaults to ~/.composer on macOS and
# ~/.config/composer on Linux)
path_prepend "$HOME/.composer/vendor/bin"
path_prepend "$HOME/.config/composer/vendor/bin"

if [ -d "$HOME/.antigravity/antigravity/bin" ]; then
  export ANTIGRAVITY_INSTALL="$HOME/.antigravity"
  path_prepend "$ANTIGRAVITY_INSTALL/antigravity/bin"
fi

if [ -d "$HOME/.bun" ]; then
  export BUN_INSTALL="$HOME/.bun"
  path_prepend "$BUN_INSTALL/bin"
fi

if [ -d /Applications/ChatWise.app ]; then
  export CHATWISE_INSTALL="/Applications/ChatWise.app/Contents/MacOS"
  path_prepend "$CHATWISE_INSTALL"
fi

if [ -d "$HOME/.deno" ]; then
  export DENO_INSTALL="$HOME/.deno"
  path_prepend "$DENO_INSTALL/bin"
fi

if [ -d "$HOME/.filen-cli" ]; then
  export FILEN_CLI_INSTALL="$HOME/.filen-cli"
  path_prepend "$FILEN_CLI_INSTALL/bin"
fi

if [ -d "$HOME/.fnm" ]; then
  export FNM_PATH="$HOME/.fnm"
elif [ -n "${XDG_DATA_HOME:-}" ] && [ -d "$XDG_DATA_HOME/fnm" ]; then
  export FNM_PATH="$XDG_DATA_HOME/fnm"
elif [ -d "$HOME/Library/Application Support/fnm" ]; then
  export FNM_PATH="$HOME/Library/Application Support/fnm"
elif [ -d "$HOME/.local/share/fnm" ]; then
  export FNM_PATH="$HOME/.local/share/fnm"
fi
if [ -n "${FNM_PATH:-}" ]; then
  path_prepend "$FNM_PATH"
fi

# fvm: keep its cache (versions, git mirror, global link) in ~/.fvm instead of
# ~/fvm. `fvm global <version>` links ~/.fvm/default (flutter, dart); `dart
# pub global activate` tools land in ~/.pub-cache/bin
export FVM_CACHE_PATH="$HOME/.fvm"
path_prepend "$FVM_CACHE_PATH/default/bin"
path_prepend "$HOME/.pub-cache/bin"

# flutter web: without Google Chrome, use the newest Chrome for Testing that
# `agent-browser install` downloaded (same lookup as 02-profile.fish)
# `find`, not a glob: zsh also sources this file, and errors on unmatched globs.
if [ -z "${CHROME_EXECUTABLE:-}" ] && [ -d "$HOME/.agent-browser/browsers" ] && [ ! -d "/Applications/Google Chrome.app" ] && ! command -v google-chrome >/dev/null 2>&1; then
  chrome_executable="$(find "$HOME/.agent-browser/browsers" -mindepth 2 -maxdepth 5 -type f \( -path '*/chrome-*/chrome' -o -path '*/chrome-*/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing' \) 2>/dev/null | sort -V | tail -n 1)"
  if [ -n "$chrome_executable" ]; then
    export CHROME_EXECUTABLE="$chrome_executable"
  fi
  unset chrome_executable
fi

path_prepend "/Applications/Ghostty.app/Contents/MacOS"

export GOPATH="$HOME/.go"
path_prepend "$GOPATH/bin"

if [ -d "$HOME/.lmstudio" ]; then
  export LM_STUDIO_INSTALL="$HOME/.lmstudio"
  path_prepend "$LM_STUDIO_INSTALL/bin"
fi

# node: keep the compile cache off /tmp, which is a quota-capped tmpfs on
# Linux boxes where it filled up and broke every /tmp write
export NODE_COMPILE_CACHE="$HOME/.cache/node-compile"

if [ -d "$HOME/.opencode" ]; then
  export OPENCODE_INSTALL="$HOME/.opencode"
  path_prepend "$OPENCODE_INSTALL/bin"
fi

if [ -d "$HOME/Library" ]; then
  export PNPM_HOME="$HOME/Library/pnpm"
else
  export PNPM_HOME="$HOME/.pnpm"
fi
path_prepend "$PNPM_HOME"

path_prepend "$HOME/.qmk_toolchains/bin"

# rex (stable wins over beta when both are installed)
for app in /Applications/Rex.app "/Applications/Rex Beta.app"; do
  if [ -x "$app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex" ]; then
    path_prepend "$app/Contents/Helpers/Rex Server.rex/Contents/MacOS"
    break
  fi
done
unset app

path_prepend "$HOME/.cargo/bin"

export YARN_INSTALL="$HOME/.yarn"
path_prepend "$YARN_INSTALL/bin"

# headless X11 display from scripts/unstable/headless-x11.sh, unless a real
# display is already present
headless_x11_env="$HOME/.local/state/headless-x11/env"
if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ] && [ -r "$headless_x11_env" ]; then
  set -a
  # shellcheck source=/dev/null
  . "$headless_x11_env"
  set +a
fi
unset headless_x11_env

export PATH
unset -f path_prepend 2>/dev/null || unset path_prepend
