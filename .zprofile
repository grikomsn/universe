if [[ -n "${HOMEBREW_PREFIX:-}" && -x "$HOMEBREW_PREFIX/bin/brew" ]]; then
  eval "$("$HOMEBREW_PREFIX/bin/brew" shellenv)"
  # shellenv just put $HOMEBREW_PREFIX/bin (core php) in front; keep the
  # keg-only php@8.5 from .profile ahead of it
  if [[ -d "$HOMEBREW_PREFIX/opt/php@8.5/bin" ]]; then
    path=("$HOMEBREW_PREFIX/opt/php@8.5/bin" "$HOMEBREW_PREFIX/opt/php@8.5/sbin" ${path:#$HOMEBREW_PREFIX/opt/php@8.5/*})
  fi
fi

# /etc/zprofile ran path_helper after .zshenv sourced .profile; source it again
# to move the entries that ended up behind /usr/bin back in front.
if [[ "$OSTYPE" == darwin* && -r "$HOME/.profile" ]]; then
  source "$HOME/.profile"
fi

# Where `mkcert -CAROOT` resolves to ($CAROOT if set, else the macOS or XDG
# data dir), checked directly to skip the subprocess.
if [[ -n "${CAROOT:-}" ]]; then
  root_cas=("$CAROOT/rootCA.pem")
else
  root_cas=("$HOME/Library/Application Support/mkcert/rootCA.pem" ${XDG_DATA_HOME:+"$XDG_DATA_HOME/mkcert/rootCA.pem"} "$HOME/.local/share/mkcert/rootCA.pem")
fi
for root_ca in "${root_cas[@]}"; do
  if [[ -f "$root_ca" ]]; then
    export NODE_EXTRA_CA_CERTS="$root_ca"
    break
  fi
done
unset root_ca root_cas

if [[ -f "$HOME/.orbstack/shell/init2.sh" ]]; then
  source "$HOME/.orbstack/shell/init2.sh" 2>/dev/null || :
fi
