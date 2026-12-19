#!/usr/bin/env bash

set -euo pipefail

# webos-tailscale.sh - install Tailscale on a rooted LG webOS TV over SSH.
# Puts Tailscale's static binaries and state in /var/lib/webosbrew/tailscale
# and starts them from a Homebrew Channel boot hook. The hook also sets DNS:
# webOS keeps /etc read-only, so tailscaled can't do that itself.

action="${1:-help}"
if (($#)); then
  shift
fi

base="/var/lib/webosbrew/tailscale"
hook="/var/lib/webosbrew/init.d/60-tailscale"
ts="$base/bin/tailscale --socket=/var/run/tailscale/tailscaled.sock"
pkgs="https://pkgs.tailscale.com/stable"

usage() {
  cat <<'EOF'
Usage:
  webos-tailscale.sh status HOST
  webos-tailscale.sh register HOST [--hostname NAME] [--version X.Y.Z]
                                   [--no-dns] [-- TAILSCALE_UP_ARGS...]
  webos-tailscale.sh deregister HOST [--purge]

Installs Tailscale on a rooted LG webOS TV. Run it on your computer; HOST is
the TV's LAN address. The TV must be on and rooted, with Homebrew Channel's SSH
server enabled. SSH asks for the root password if your key isn't on the TV;
Homebrew Channel's default is "alpine".

register prints a sign-in link and waits up to 10 minutes for it. Run it again
to update Tailscale or change its settings. It doesn't reboot the TV.
  --hostname NAME  the TV's name on the tailnet
  --version X.Y.Z  default: the latest stable version
  --no-dns         keep the TV's own DNS
Arguments after -- go to `tailscale up`, and are used only when signing in.

deregister keeps the sign-in, so register can bring the TV back without a new
link. --purge signs out and deletes it.

To stop Tailscale starting at boot without removing it, on the TV:
  chmod -x /var/lib/webosbrew/init.d/60-tailscale
`tailscale status` on the TV always warns that it failed to set the DNS
configuration. That is expected; the boot hook does it instead.
EOF
}

die() {
  echo "$*" >&2
  exit 1
}

case "$action" in
status | register | deregister) ;;
-h | --help | help)
  usage
  exit 0
  ;;
*)
  echo "Unknown action: $action" >&2
  usage >&2
  exit 1
  ;;
esac

host=""
name=""
version=""
dns=true
purge=0
up_args=()

while (($#)); do
  case "$1" in
  --hostname | --version)
    [[ "$action" == register ]] || die "$1 only works with register"
    [[ -n "${2:-}" ]] || die "$1 needs a value"
    if [[ "$1" == --hostname ]]; then name="$2"; else version="$2"; fi
    shift 2
    ;;
  --no-dns)
    [[ "$action" == register ]] || die "$1 only works with register"
    dns=false
    shift
    ;;
  --purge)
    [[ "$action" == deregister ]] || die "$1 only works with deregister"
    purge=1
    shift
    ;;
  --)
    [[ "$action" == register ]] || die "-- only works with register"
    shift
    up_args=("$@")
    break
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  -*) die "Unknown argument: $1" ;;
  *)
    [[ -z "$host" ]] || die "Only one HOST at a time"
    host="$1"
    shift
    ;;
  esac
done

[[ -n "$host" ]] || die "HOST is missing. Try: webos-tailscale.sh --help"
[[ "$host" == *@* ]] || host="root@$host"
[[ -z "$name" || "$name" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$ ]] ||
  die "--hostname can only use letters, digits and hyphens"
[[ -z "$version" || "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
  die "--version must look like 1.106.6"

tmp="$(mktemp -d)"
cleanup() {
  ssh -o ControlPath="$tmp/ssh" -O exit "$host" 2>/dev/null || true
  rm -rf "$tmp"
}
trap cleanup EXIT

# One shared connection, so a password is asked for once at most.
connect() {
  ssh -fNM -o ControlPath="$tmp/ssh" -o ConnectTimeout=10 \
    -o ServerAliveInterval=15 -o LogLevel=ERROR "$host" ||
    die "Can't log in to $host. Is the TV on, with SSH enabled in Homebrew Channel?"
}

tv() {
  ssh -o ControlPath="$tmp/ssh" -o LogLevel=ERROR "$host" "$@"
}

sha256() {
  if command -v sha256sum >/dev/null; then
    sha256sum "$1"
  else
    shasum -a 256 "$1"
  fi | cut -d' ' -f1
}

boot_hook() {
  cat <<'EOF'
#!/bin/sh
# Start tailscaled at boot, then point the TV's DNS at Tailscale.
# Installed by webos-tailscale.sh.
# Returns at once, so it can't hold up Homebrew Channel's failsafe reset.
# Never logs in or changes Tailscale settings.
# Disable: chmod -x this file, then reboot.
base=/var/lib/webosbrew/tailscale
run=/var/run/tailscale
# The real file behind /etc/resolv.conf; /etc itself is read-only.
resolv=$(readlink -f /etc/resolv.conf)

[ -c /dev/net/tun ] || exit 0
[ -x "$base/bin/tailscaled" ] || exit 0
umask 077
mkdir -p "$run" "$base/state"

if ! pidof tailscaled >/dev/null; then
  setsid "$base/bin/tailscaled" \
    --tun=tailscale0 \
    --statedir="$base/state" \
    --state="$base/state/tailscaled.state" \
    --socket="$run/tailscaled.sock" \
    >"$run/tailscaled.log" 2>&1 </dev/null &
fi

ts() {
  "$base/bin/tailscale" --socket="$run/tailscaled.sock" "$@"
}

# Keep the TV's own DNS until Tailscale's resolver answers. 127.0.0.1 is the
# TV's resolver, used again if Tailscale stops.
(
  until timeout 5 nslookup controlplane.tailscale.com 100.100.100.100; do
    sleep 5
  done
  ts debug prefs | grep -q '"CorpDNS": true' || exit 0
  grep -q " $resolv " /proc/mounts && exit 0
  suffix=$(ts status --json --peers=false |
    sed -n 's/.*"MagicDNSSuffix": "\([^"]*\)".*/\1/p' | head -n 1)
  {
    echo "# Set by /var/lib/webosbrew/init.d/60-tailscale"
    echo "nameserver 100.100.100.100"
    echo "nameserver 127.0.0.1"
    [ -z "$suffix" ] || echo "search $suffix"
    echo "options timeout:1 attempts:2"
  } >"$run/resolv.conf"
  # Apps don't run as root and need to read it.
  chmod 755 "$run"
  chmod 644 "$run/resolv.conf"
  mount --bind "$run/resolv.conf" "$resolv" &&
    mount -o bind,remount,ro "$run/resolv.conf" "$resolv"
) >/dev/null 2>&1 </dev/null &
exit 0
EOF
}

# Print the TV's CPU type, or explain why Tailscale can't go on this device.
preflight() {
  tv sh -s <<'EOF'
fail() {
  echo "$*" >&2
  exit 1
}
[ "$(id -u)" = 0 ] || fail "Not logged in as root."
[ -d /var/lib/webosbrew ] || fail "No /var/lib/webosbrew: is this a rooted webOS TV with Homebrew Channel?"
[ -c /dev/net/tun ] || fail "This TV's kernel has no /dev/net/tun, which Tailscale needs."
for pid in $(pidof tailscaled); do
  case "$(readlink "/proc/$pid/exe")" in
  /var/lib/webosbrew/tailscale/bin/*) ;;
  *) fail "Another Tailscale is already running: $(readlink "/proc/$pid/exe"). Remove it first." ;;
  esac
done
uname -m
EOF
}

# Stopping tailscaled over a Tailscale connection would cut us off halfway.
require_lan() {
  local client
  # shellcheck disable=SC2016
  client="$(tv 'echo "${SSH_CONNECTION%% *}"')"
  case "${client#::ffff:}" in
  100.6[4-9].* | 100.[7-9][0-9].* | 100.1[01][0-9].* | 100.12[0-7].* | fd7a:115c:a1e0:*)
    die "This stops Tailscale on the TV, but you're connected through it. Use the TV's LAN address."
    ;;
  esac
}

stop_daemon() {
  tv sh -s <<'EOF'
pid=$(pidof tailscaled) || exit 0
kill $pid
for _ in 1 2 3 4 5 6 7 8 9 10; do
  pidof tailscaled >/dev/null || exit 0
  sleep 1
done
echo "tailscaled did not stop" >&2
exit 1
EOF
}

undo_dns() {
  tv sh -s <<'EOF'
resolv=$(readlink -f /etc/resolv.conf)
grep -q " $resolv " /proc/mounts || exit 0
# Leave a mount that isn't ours alone.
grep -q "init.d/60-tailscale" "$resolv" || exit 0
umount "$resolv"
EOF
}

backend_state() {
  tv "$ts status --json --peers=false 2>/dev/null" |
    sed -n 's/.*"BackendState": "\([^"]*\)".*/\1/p'
}

install_binaries() {
  local arch="$1" tarball dir file need free
  tarball="tailscale_${version}_$arch.tgz"
  dir="$tmp/${tarball%.tgz}"

  echo "Downloading Tailscale $version ($arch)"
  curl -fsSL -o "$tmp/$tarball" "$pkgs/$tarball" ||
    die "Can't download $pkgs/$tarball"
  curl -fsSL -o "$tmp/sum" "$pkgs/$tarball.sha256"
  [[ "$(sha256 "$tmp/$tarball")" == "$(tr -d '[:space:]' <"$tmp/sum")" ]] ||
    die "Checksum mismatch on $tarball"
  tar -xzf "$tmp/$tarball" -C "$tmp"

  need="$(du -sk "$dir" | cut -f1)"
  free="$(tv "df -Pk /var/lib/webosbrew | awk 'NR == 2 { print \$4 }'")"
  ((free > need + 20480)) ||
    die "Not enough space on the TV: $((free / 1024)) MB free, $((need / 1024 + 20)) MB needed"

  tv "umask 077; mkdir -p $base/bin $base/state"
  echo "Copying $((need / 1024)) MB to the TV. Over Wi-Fi this can take a few minutes."
  for file in tailscale tailscaled; do
    tv "cat >$base/bin/$file.new" <"$dir/$file"
    [[ "$(tv "sha256sum $base/bin/$file.new" | cut -d' ' -f1)" == "$(sha256 "$dir/$file")" ]] ||
      die "$file was damaged on the way to the TV. Nothing was replaced; try again."
  done
  stop_daemon
  tv "cd $base/bin && chmod 755 tailscale.new tailscaled.new &&
    mv tailscale.new tailscale && mv tailscaled.new tailscaled"
}

register() {
  local machine arch installed state flags tries summary

  machine="$(preflight)"
  case "$machine" in
  aarch64) arch=arm64 ;;
  armv7*) arch=arm ;;
  *) die "Unsupported CPU: $machine" ;;
  esac

  if [[ -z "$version" ]]; then
    version="$(curl -fsSL "$pkgs/?mode=json" |
      sed -n 's/.*"TarballsVersion": "\([0-9.]*\)".*/\1/p')"
    [[ -n "$version" ]] || die "Can't find the latest version. Pass --version."
  fi

  installed="$(tv "[ ! -x $base/bin/tailscaled ] || $base/bin/tailscale version" | head -n 1)"
  if [[ "$installed" == "$version" ]]; then
    echo "Tailscale $version is already on the TV"
  else
    [[ -z "$installed" ]] || require_lan
    install_binaries "$arch"
  fi

  # Run the hook from its staging place. It only starts at boot once
  # everything below has worked.
  boot_hook | tv "cat >$base/60-tailscale && chmod 755 $base/60-tailscale && $base/60-tailscale"
  tries=20
  until state="$(backend_state)" && [[ -n "$state" && "$state" != NoState && "$state" != Starting ]]; do
    ((tries-- > 0)) || die "tailscaled did not start. See /var/run/tailscale/tailscaled.log on the TV."
    sleep 1
  done

  # netfilter is off because webOS kernels lack the iptables filter table.
  flags="--netfilter-mode=off --accept-dns=$dns"
  [[ -z "$name" ]] || flags+=" --hostname=$name"
  if [[ "$state" == NeedsLogin ]]; then
    if [[ -z "$name" ]]; then
      # Signing in again: `up` insists on hearing about a name set earlier.
      name="$(tv "$ts debug prefs" | sed -n 's/.*"Hostname": "\([^"]*\)".*/\1/p')"
      [[ -z "$name" ]] || flags+=" --hostname=$name"
    fi
    if ((${#up_args[@]})); then
      flags+="$(printf ' %q' "${up_args[@]}")"
    fi
    tv "$ts up --timeout=10m $flags" || die "Sign-in did not finish. Run register again for a new link."
  else
    tv "$ts set $flags"
    [[ "$state" == Running ]] || tv "$ts up --timeout=1m"
  fi

  if [[ "$dns" == true ]]; then
    # Start the hook's DNS step again, in case DNS was off until now.
    tv "$base/60-tailscale"
    tries=30
    # shellcheck disable=SC2016
    until tv 'grep -q "init.d/60-tailscale" /etc/resolv.conf'; do
      if ((tries-- == 0)); then
        echo "Warning: the TV isn't using Tailscale's DNS yet. Check again with status." >&2
        break
      fi
      sleep 1
    done
  else
    undo_dns
  fi

  tv "mkdir -p ${hook%/*} && mv $base/60-tailscale $hook"
  summary="$(status)"
  echo "$summary"
  echo
  echo "Restart the TV when it's free, wait two minutes, then run status."
  if [[ "$summary" != *"Key expiry: never"* ]]; then
    echo "Turn off key expiry for this TV in the Tailscale admin console, or it"
    echo "drops off the tailnet on the date above."
  fi
}

status() {
  tv sh -s <<'EOF'
base=/var/lib/webosbrew/tailscale
hook=/var/lib/webosbrew/init.d/60-tailscale
ts="$base/bin/tailscale --socket=/var/run/tailscale/tailscaled.sock"
model=$(tr ' ' '\n' </proc/cmdline | sed -n 's/^modelName=//p')
echo "TV:         ${model:-unknown model}, up $(($(cut -d. -f1 /proc/uptime) / 60)) min"
if [ ! -x "$base/bin/tailscaled" ]; then
  echo "Tailscale:  not installed"
  [ ! -s "$base/state/tailscaled.state" ] || echo "Sign-in:    kept from an earlier install"
  exit 0
fi
echo "Tailscale:  $("$base/bin/tailscale" version | head -n 1)"
if [ -x "$hook" ]; then echo "Boot hook:  on"; else echo "Boot hook:  off"; fi
if grep -q "init.d/60-tailscale" /etc/resolv.conf; then echo "DNS:        Tailscale"; else echo "DNS:        the TV's own"; fi
if ! pidof tailscaled >/dev/null; then
  echo "State:      not running"
  exit 0
fi
field() {
  echo "$json" | sed -n "s/.*\"$1\": \"\([^\"]*\)\".*/\1/p" | head -n 1
}
json=$($ts status --json --peers=false)
name=$(field DNSName)
expiry=$(field KeyExpiry)
echo "State:      $(field BackendState)"
echo "Name:       ${name%.}"
echo "Address:    $($ts ip -4 2>/dev/null)"
echo "Key expiry: ${expiry:-never}"
EOF
}

deregister() {
  require_lan
  if ((purge)) && tv "pidof tailscaled >/dev/null && [ -x $base/bin/tailscale ]"; then
    tv "$ts logout" ||
      echo "Warning: sign-out failed. Remove the TV in the Tailscale admin console." >&2
  fi
  undo_dns
  # Only our own daemon: another install is none of our business.
  if tv "[ -x $base/bin/tailscaled ]"; then
    stop_daemon
  fi
  tv "rm -rf $hook $base/bin $base/60-tailscale /var/run/tailscale"
  if ((purge)); then
    tv "rm -rf $base"
  fi
  status
}

connect
"$action"
