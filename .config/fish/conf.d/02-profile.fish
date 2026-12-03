# antigravity (~/.antigravity itself always exists: vscode-migrate.sh links it
# to ~/.vscode, so check for the CLI)
if test -d $HOME/.antigravity/antigravity/bin
    set -gx ANTIGRAVITY_INSTALL $HOME/.antigravity
    fish_add_path $ANTIGRAVITY_INSTALL/antigravity/bin
end

# bun
if test -d $HOME/.bun
    set -gx BUN_INSTALL $HOME/.bun
    fish_add_path $BUN_INSTALL/bin
end

# chatwise
if test -d /Applications/ChatWise.app
    set -gx CHATWISE_INSTALL /Applications/ChatWise.app/Contents/MacOS
    fish_add_path $CHATWISE_INSTALL
end

# composer globals (COMPOSER_HOME defaults to ~/.composer on macOS and
# ~/.config/composer on Linux)
for composer_bin in $HOME/.composer/vendor/bin $HOME/.config/composer/vendor/bin
    if test -d $composer_bin
        fish_add_path $composer_bin
    end
end

# deno
if test -d $HOME/.deno
    set -gx DENO_INSTALL $HOME/.deno
    fish_add_path $DENO_INSTALL/bin
end

# filen-cli
if test -d $HOME/.filen-cli
    set -gx FILEN_CLI_INSTALL $HOME/.filen-cli
    fish_add_path $FILEN_CLI_INSTALL/bin
end

# fnm
if not type -q fnm
    if test -d $HOME/.fnm
        set -gx FNM_PATH $HOME/.fnm
    else if test -n "$XDG_DATA_HOME"
        set -gx FNM_PATH $XDG_DATA_HOME/fnm
    else if test (uname -s) = Darwin
        set -gx FNM_PATH "$HOME/Library/Application Support/fnm"
    else
        set -gx FNM_PATH $HOME/.local/share/fnm
    end
    fish_add_path $FNM_PATH
end
if status is-interactive; and type -q fnm
    fnm env --use-on-cd | source
end

# fvm: keep its cache (versions, git mirror, global link) in ~/.fvm instead of
# ~/fvm. `fvm global <version>` links ~/.fvm/default (flutter, dart); `dart
# pub global activate` tools land in ~/.pub-cache/bin
set -gx FVM_CACHE_PATH $HOME/.fvm
if test -d $FVM_CACHE_PATH/default/bin
    fish_add_path $FVM_CACHE_PATH/default/bin
end
if test -d $HOME/.pub-cache/bin
    fish_add_path $HOME/.pub-cache/bin
end

# flutter web: without Google Chrome, use the newest Chrome for Testing that
# `agent-browser install` downloaded (same lookup as .profile)
if not set -q CHROME_EXECUTABLE; and not test -d "/Applications/Google Chrome.app"; and not type -q google-chrome
    set -l chromes $HOME/.agent-browser/browsers/chrome-*/{chrome,"Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"}
    if set -q chromes[1]
        set -gx CHROME_EXECUTABLE (printf '%s\n' $chromes | sort -V | tail -n 1)
    end
end

# ghostty
if test -d /Applications/Ghostty.app/Contents/MacOS
    fish_add_path /Applications/Ghostty.app/Contents/MacOS
end

# go
set -gx GOPATH $HOME/.go
if test -d $GOPATH
    fish_add_path $GOPATH/bin
end

# lmstudio
if test -d $HOME/.lmstudio
    set -gx LM_STUDIO_INSTALL $HOME/.lmstudio
    fish_add_path $LM_STUDIO_INSTALL/bin
end

# mkcert: check where `mkcert -CAROOT` resolves to ($CAROOT if set, else the
# macOS or XDG data dir) instead of spawning it, which cost ~30ms per login
if status is-login
    set -l root_cas $CAROOT/rootCA.pem
    set -q CAROOT; or set root_cas "$HOME/Library/Application Support/mkcert/rootCA.pem" $XDG_DATA_HOME/mkcert/rootCA.pem $HOME/.local/share/mkcert/rootCA.pem
    for root_ca in $root_cas
        if test -f $root_ca
            set -gx NODE_EXTRA_CA_CERTS $root_ca
            break
        end
    end
end

# node: keep the compile cache off /tmp, which is a quota-capped tmpfs on
# Linux boxes where it filled up and broke every /tmp write
set -gx NODE_COMPILE_CACHE $HOME/.cache/node-compile

# opencode
if test -d $HOME/.opencode
    set -gx OPENCODE_INSTALL $HOME/.opencode
    fish_add_path $OPENCODE_INSTALL/bin
end

# orbstack
if status is-login; and test -f $HOME/.orbstack/shell/init2.fish
    # @fish-lsp-disable-next-line 1004
    source $HOME/.orbstack/shell/init2.fish 2>/dev/null || :
end

# php: Homebrew's php@8.5 is keg-only, and `composer` depends on the newer core
# php; put 8.5 first so php, pecl and composer (an `env php` script) use it.
# fish_user_paths entries added later win, and every fish_add_path rebuilds
# PATH with them in front, so this lands ahead of 01-brew.fish's
# $HOMEBREW_PREFIX/bin (even after `brew shellenv`). Keep in sync with the
# Brewfile.
if set -q HOMEBREW_PREFIX; and test -d $HOMEBREW_PREFIX/opt/php@8.5/bin
    fish_add_path $HOMEBREW_PREFIX/opt/php@8.5/bin $HOMEBREW_PREFIX/opt/php@8.5/sbin
end

# pnpm
if test -d $HOME/Library
    set -gx PNPM_HOME $HOME/Library/pnpm
else
    set -gx PNPM_HOME $HOME/.pnpm
end
fish_add_path $PNPM_HOME

# qmk_toolchains
if test -d $HOME/.qmk_toolchains
    fish_add_path $HOME/.qmk_toolchains/bin
end

# rex (stable wins over beta when both are installed)
for app in /Applications/Rex.app "/Applications/Rex Beta.app"
    set -l rex_bin "$app/Contents/Helpers/Rex Server.rex/Contents/MacOS"
    if test -x "$rex_bin/rex"
        fish_add_path $rex_bin
        break
    end
end

# rust
if test -d $HOME/.cargo
    source "$HOME/.cargo/env.fish"
end

# yarn
set -gx YARN_INSTALL $HOME/.yarn
fish_add_path $YARN_INSTALL/bin
