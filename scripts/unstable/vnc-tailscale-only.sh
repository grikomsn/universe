#!/usr/bin/env bash

set -euo pipefail

# vnc-tailscale-only.sh - refuse VNC (and optionally SSH) connections that
# don't come from the tailnet. macOS: pf rules in a com.apple/* sub-anchor,
# loaded at boot by a LaunchDaemon, so /etc/pf.conf stays untouched. Linux:
# firewalld rich rules in the default zone.

action="${1:-status}"
if (($#)); then
  shift
fi
with_ssh=0

# Tailscale's address ranges, the same on every tailnet.
tailnet4="100.64.0.0/10"
tailnet6="fd7a:115c:a1e0::/48"

label="local.vnc-tailscale-only"
anchor="com.apple/250.VNCTailscaleOnly"
rules_file="/etc/pf.anchors/vnc-tailscale-only"
plist="/Library/LaunchDaemons/$label.plist"

usage() {
  cat <<'EOF'
Usage:
  vnc-tailscale-only.sh status
  vnc-tailscale-only.sh register [--ssh]
  vnc-tailscale-only.sh deregister

Blocks VNC from everywhere except Tailscale and this machine itself:
TCP and UDP 5900-5902 on macOS, TCP 5900 on Linux. --ssh also blocks port 22;
if Tailscale then breaks, you need to be at the machine to get back in.
Re-running register replaces the earlier rules, so leaving out --ssh reopens
SSH. Uses sudo.

This only restricts the port. Turning VNC on is separate:
  macOS:  System Settings > General > Sharing > Screen Sharing
  GNOME:  grdctl vnc set-auth-method password
          grdctl vnc set-password          # 8 characters at most
          grdctl vnc disable-view-only
          gsettings set org.gnome.desktop.remote-desktop.vnc encryption "['none']"
          grdctl vnc enable
GNOME refuses connections while the screen is locked; over SSH, find the
session with `loginctl` and run `loginctl unlock-session ID` first.
EOF
}

while (($#)); do
  case "$1" in
  --ssh)
    with_ssh=1
    shift
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    echo "Unknown argument: $1" >&2
    usage >&2
    exit 1
    ;;
  esac
done

pf_rules() {
  local ports="5900:5902"
  ((with_ssh)) && ports="{ 22, 5900:5902 }"
  cat <<EOF
block drop in quick on ! lo0 inet proto { tcp udp } from ! $tailnet4 to any port $ports
block drop in quick on ! lo0 inet6 proto { tcp udp } from ! $tailnet6 to any port $ports
EOF
}

launchd_plist() {
  cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$label</string>
  <key>ProgramArguments</key>
  <array>
    <string>/sbin/pfctl</string>
    <string>-E</string>
    <string>-a</string>
    <string>$anchor</string>
    <string>-f</string>
    <string>$rules_file</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
</dict>
</plist>
EOF
}

darwin_loaded_rules() {
  sudo pfctl -a "$anchor" -s rules 2>/dev/null || true
}

darwin_status() {
  local rules
  rules="$(darwin_loaded_rules)"
  echo "pf:          $(sudo pfctl -s info 2>/dev/null | awk '/^Status:/ {print $2}')"
  echo "boot daemon: $([[ -f "$plist" ]] && echo installed || echo absent)"
  echo "rules:       ${rules:-none loaded}"
}

darwin_register() {
  local tmp tries=25
  tmp="$(mktemp -d)"
  # shellcheck disable=SC2064
  trap "rm -rf '$tmp'" EXIT
  pf_rules >"$tmp/rules"
  launchd_plist >"$tmp/plist"
  # Check both files before anything is installed.
  /sbin/pfctl -nf "$tmp/rules" 2>/dev/null
  plutil -lint -s "$tmp/plist"

  sudo install -o root -g wheel -m 644 "$tmp/rules" "$rules_file"
  sudo install -o root -g wheel -m 644 "$tmp/plist" "$plist"
  if sudo launchctl print "system/$label" >/dev/null 2>&1; then
    # Already loaded: run it again to pick up the new rules.
    sudo launchctl kickstart -k "system/$label"
  else
    sudo launchctl bootstrap system "$plist"
  fi

  # The daemon runs on its own, so wait until pf holds the expected rules.
  local want
  want="$(/sbin/pfctl -vnf "$tmp/rules" 2>/dev/null | grep -c '^block')"
  until [[ "$(darwin_loaded_rules | grep -c '^block')" == "$want" ]]; do
    if ((--tries == 0)); then
      darwin_status
      echo "pf did not load the rules" >&2
      exit 1
    fi
    sleep 0.2
  done
  darwin_status
}

darwin_deregister() {
  sudo launchctl bootout "system/$label" 2>/dev/null || true
  sudo pfctl -a "$anchor" -F rules 2>/dev/null || true
  sudo rm -f "$plist" "$rules_file"
  # pf itself stays enabled until reboot; without these rules it blocks nothing.
  darwin_status
}

linux_rule() {
  local family="$1" source="$2" port="$3"
  echo "rule priority=\"-10\" family=\"$family\" source NOT address=\"$source\" port port=\"$port\" protocol=\"tcp\" reject"
}

# Apply one change to the running firewall and the saved one, without a
# reload: that would drop the rules Docker adds at runtime.
linux_apply() {
  local change="$1" port="$2" zone rule scope
  zone="$(firewall-cmd --get-default-zone)"
  for rule in "$(linux_rule ipv4 "$tailnet4" "$port")" "$(linux_rule ipv6 "$tailnet6" "$port")"; do
    for scope in "" --permanent; do
      if sudo firewall-cmd ${scope:+"$scope"} --zone="$zone" --query-rich-rule="$rule" >/dev/null; then
        [[ "$change" == add ]] && continue
      else
        [[ "$change" == remove ]] && continue
      fi
      sudo firewall-cmd ${scope:+"$scope"} --zone="$zone" "--$change-rich-rule=$rule" >/dev/null
    done
  done
}

linux_status() {
  local zone
  zone="$(firewall-cmd --get-default-zone)"
  echo "zone:  $zone"
  echo "now:   $(sudo firewall-cmd --zone="$zone" --list-rich-rules)"
  echo "saved: $(sudo firewall-cmd --permanent --zone="$zone" --list-rich-rules)"
}

linux_register() {
  linux_apply add 5900
  if ((with_ssh)); then
    linux_apply add 22
  else
    linux_apply remove 22
  fi
  linux_status
}

linux_deregister() {
  linux_apply remove 5900
  linux_apply remove 22
  linux_status
}

case "$(uname -s)" in
Darwin) os=darwin ;;
Linux)
  os=linux
  command -v firewall-cmd >/dev/null || {
    echo "firewalld is required on Linux" >&2
    exit 1
  }
  ;;
*)
  echo "unsupported OS: $(uname -s)" >&2
  exit 1
  ;;
esac

case "$action" in
status | register | deregister) "${os}_$action" ;;
-h | --help | help) usage ;;
*)
  echo "Unknown action: $action" >&2
  usage >&2
  exit 1
  ;;
esac
