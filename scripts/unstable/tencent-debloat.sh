#!/usr/bin/env bash
set -Eeuo pipefail

action="${1:-status}"

usage() {
  cat <<'EOF'
Usage: tencent-debloat.sh {status|apply}

Removes the Tencent Cloud software preinstalled on a Debian VPS (also on
resellers of Tencent Lighthouse, such as SumoPod) and blocks its endpoints:
  - agents: tat_agent (remote commands), YunJing (security), Stargate and
    Barad (monitoring), onion_check
  - boot hooks: rc.local tuning scripts, the qcloud udev rule, and the
    cloud-init vendor data that runs provider scripts as root at every boot
  - apt, NTP, DNS, Go, npm and pip settings that point at Tencent
  - firewalld policy "block-tencent" for 169.254.0.0/16 and Tencent DNS, plus
    "block-tencent-ctr" for containers; run apply again after installing Docker

Run as a sudo-capable user, after ssh-server.sh, tailscale-ssh.sh and
vps-harden.sh. Needs firewalld. Reboot afterwards, then run status.

Keeps /usr/local/qcloud/python, because cloud-init runs from it. The provider
panel's password reset probably stops working; its VNC console does not
depend on any of this. Removed files are archived in /root first.
EOF
}

case "$action" in
status | apply) ;;
-h | --help | help)
  usage
  exit 0
  ;;
*)
  usage >&2
  exit 2
  ;;
esac

# Debian keeps sysctl, chronyd and friends in sbin, off a regular user's PATH.
PATH="$PATH:/usr/sbin:/sbin"

qcloud="/usr/local/qcloud"
policy="block-tencent"
container_policy="block-tencent-ctr" # firewalld limits names to 17 characters
blocked_nets=(169.254.0.0/16 183.60.83.19 183.60.82.98)
# The agents live in these folders; an immutable file keeps each one from
# being recreated.
agent_dirs=(tat_agent YunJing stargate monitor onion_check)
other_dirs=(action cpuidle gpu irq rps scripts udev_run xps)
processes=(YDLive YDService sgagent tat_agent)
hosts_begin="# BEGIN universe tencent-debloat"
hosts_end="# END universe tencent-debloat"

[[ "$(uname -s)" == "Linux" ]] || {
  echo "Linux only." >&2
  exit 1
}
if ((EUID == 0)); then
  echo "Run as your sudo-capable user, not root; this script invokes sudo itself." >&2
  exit 1
fi
sudo -n true 2>/dev/null || sudo -v

confirm() {
  local expected="$1"
  local response
  printf 'Type %s to continue: ' "$expected"
  read -r response
  [[ "$response" == "$expected" ]]
}

blocked_hosts() {
  printf '%s\n' \
    {invoke,notify,forward}.tat-tc.{tencent.cn,tencent.com.cn,tencentyun.com} \
    {invoke,notify,forward}.tat.tencent-cloud.com \
    {u,uo,up,uop,ucop,s,so,sp,sop,scop,lo}.yd.{tencentyun.com,qcloud.com} \
    {update2.agent,receiver.barad,metadata,ntpupdate,eventproxy}.tencentyun.com \
    time{1,2,3,4,5}.tencentyun.com \
    mirrors.{tencentyun.com,tencent.com,cloud.tencent.com}
}

running_agents() {
  local name
  for name in "${processes[@]}" barad_agent; do
    pgrep -a -x "$name" || true
  done
}

status_report() {
  local running path net
  running="$(running_agents)"
  printf 'Agents running:     %s\n' "${running:-none}"
  printf 'Left in %s:\n' "$qcloud"
  sudo find "$qcloud" -mindepth 1 -maxdepth 1 -type d -printf '  %f\n' 2>/dev/null | sort
  printf 'Boot hooks:\n'
  for path in /etc/rc.local /etc/udev/rules.d/80-qcloud-nic.rules \
    /etc/cron.d/sgagenttask /etc/cron.d/yunjing \
    /var/lib/cloud/scripts/per-boot/cloudRun.sh; do
    if sudo grep -qsE 'qcloud' "$path"; then
      printf '  %s\n' "$path"
    fi
  done
  printf 'Vendor data:        '
  if grep -qsE '^[[:space:]]*enabled: false' /etc/cloud/cloud.cfg.d/99-no-vendor-data.cfg; then
    printf 'disabled\n'
  else
    printf 'ENABLED (provider scripts may run as root at boot)\n'
  fi
  printf 'Firewall policy:\n'
  sudo firewall-cmd --policy="$policy" --list-rich-rules 2>/dev/null | sed 's/^/  /' || true
  printf 'Provider endpoints:\n'
  for net in 169.254.0.138/443 169.254.0.170/80 169.254.0.23/80 183.60.83.19/53; do
    if timeout 3 bash -c "</dev/tcp/$net" 2>/dev/null; then
      printf '  %-20s REACHABLE\n' "$net"
    else
      printf '  %-20s unreachable\n' "$net"
    fi
  done
  printf 'Settings that name Tencent:\n'
  sudo grep -rIlE '^[^#]*tencent(yun)?\.(com|cn)' /etc/apt/sources.list /etc/apt/sources.list.d \
    /etc/chrony/chrony.conf /etc/environment /etc/profile.d /etc/systemd/timesyncd.conf.d \
    /root/.npmrc /root/.pip /root/.pydistutils.cfg 2>/dev/null | sed 's/^/  /' || true
}

backup() {
  local archive candidate paths=()
  archive="/root/tencent-debloat-$(date +%Y%m%d-%H%M%S).tgz"
  for candidate in "${agent_dirs[@]/#/$qcloud/}" "${other_dirs[@]/#/$qcloud/}" \
    /etc/apt/sources.list /etc/chrony/chrony.conf /etc/cron.d/sgagenttask /etc/cron.d/yunjing \
    /etc/dhcpcd.conf /etc/environment /etc/hosts /etc/profile.d/go_conf.sh /etc/rc.local \
    /etc/systemd/system/tat_agent.service /etc/systemd/timesyncd.conf.d \
    /etc/udev/rules.d/80-qcloud-nic.rules /root/.npmrc /root/.pip /root/.pydistutils.cfg \
    /usr/lib/systemd/system/nv_gpu_shutdown_pm.service /var/lib/cloud/scripts/per-boot \
    /var/spool/cron/crontabs/root; do
    if sudo test -e "$candidate"; then
      paths+=("${candidate#/}")
    fi
  done
  # Running agents keep writing logs; tar exits 1 for files that changed.
  sudo sh -c 'umask 077; out=$1; shift; tar czf "$out" -C / --warning=no-file-changed --exclude="*.sock" "$@" || [ $? -eq 1 ]' \
    sh "$archive" "${paths[@]}"
  sudo tar tzf "$archive" >/dev/null
  echo "Archived ${#paths[@]} paths in $archive"
}

# Move apt, time and DNS off Tencent before its network is blocked.
replace_settings() {
  local codename
  # shellcheck source=/dev/null
  codename="$(. /etc/os-release && printf '%s' "$VERSION_CODENAME")"
  if grep -qs 'tencent' /etc/apt/sources.list; then
    sudo tee /etc/apt/sources.list >/dev/null <<EOF
deb http://deb.debian.org/debian $codename main contrib non-free non-free-firmware
deb http://deb.debian.org/debian $codename-updates main contrib non-free non-free-firmware
deb http://security.debian.org/debian-security $codename-security main contrib non-free-firmware
EOF
  fi
  if [[ -f /etc/chrony/chrony.conf ]] && grep -q 'tencent' /etc/chrony/chrony.conf; then
    sudo sed -i -E '/^(server|pool) .*tencent/d' /etc/chrony/chrony.conf
    if ! grep -qE '^(server|pool) ' /etc/chrony/chrony.conf; then
      echo 'pool 2.debian.pool.ntp.org iburst' | sudo tee -a /etc/chrony/chrony.conf >/dev/null
    fi
    sudo systemctl restart chrony
  fi
  if grep -qs 'tencent' /etc/systemd/timesyncd.conf.d/cloud-init.conf; then
    sudo rm -f /etc/systemd/timesyncd.conf.d/cloud-init.conf
  fi

  # Only used until Tailscale DNS is up; the DHCP servers are Tencent's.
  if [[ -f /etc/dhcpcd.conf ]] && ! grep -q '^static domain_name_servers=' /etc/dhcpcd.conf; then
    local interface
    interface="$(ip -4 route show default | awk '{for (i = 1; i < NF; i++) if ($i == "dev") {print $(i + 1); exit}}')"
    sudo sed -i -E 's/^(option .*ntp_servers)/#\1/' /etc/dhcpcd.conf
    printf '\n# Ignore the provider DNS servers from DHCP.\ninterface %s\nstatic domain_name_servers=9.9.9.9 149.112.112.112\n' \
      "${interface:?no default route}" | sudo tee -a /etc/dhcpcd.conf >/dev/null
  fi

  sudo sed -i '/mirrors\.tencent/d' /etc/environment
  local file
  for file in /etc/profile.d/go_conf.sh /root/.npmrc /root/.pip/pip.conf /root/.pydistutils.cfg; do
    if sudo grep -qs 'mirrors\.tencent' "$file"; then
      sudo rm -f "$file"
    fi
  done
}

# The provider's config drive carries vendor data whose bootcmd copies scripts
# to disk and runs them as root at every boot.
disable_vendor_data() {
  [[ -d /etc/cloud ]] || return 0
  sudo install -d -m 755 /etc/cloud/cloud.cfg.d
  printf 'vendor_data:\n  enabled: false\n' |
    sudo tee /etc/cloud/cloud.cfg.d/99-no-vendor-data.cfg >/dev/null
  printf 'datasource_list: [ ConfigDrive, None ]\n' |
    sudo tee /etc/cloud/cloud.cfg.d/99-local-datasource.cfg >/dev/null
  printf 'apt:\n  preserve_sources_list: true\n' |
    sudo tee /etc/cloud/cloud.cfg.d/99-apt-sources.cfg >/dev/null
  # cloud-init still merges the cached copy when consumption is off.
  sudo rm -f /var/lib/cloud/instance/vendor-cloud-config.txt \
    /var/lib/cloud/scripts/per-boot/cloudRun.sh
}

remove_agents() {
  local name dir crontab_now
  # Cron first, so nothing is restarted.
  sudo rm -f /etc/cron.d/sgagenttask /etc/cron.d/yunjing
  crontab_now="$(sudo crontab -l 2>/dev/null || true)"
  if [[ "$crontab_now" == *"$qcloud"* ]]; then
    { grep -v "$qcloud" <<<"$crontab_now" || true; } | sudo crontab -
  fi
  sudo systemctl disable --now tat_agent.service nv_gpu_shutdown_pm.service 2>/dev/null || true

  # YDLive and YDService restart each other: freeze every agent, delete the
  # programs, then kill what is left.
  for name in "${processes[@]}" "${processes[@]}"; do
    sudo pkill -STOP -x "$name" || true
  done
  for dir in "${agent_dirs[@]}" "${other_dirs[@]}"; do
    # Placeholders from an earlier run are immutable files, not directories.
    if sudo test -d "$qcloud/$dir"; then
      sudo rm -rf "${qcloud:?}/$dir"
    fi
  done
  for name in "${processes[@]}"; do
    sudo pkill -KILL -x "$name" || true
  done
  sleep 2
  if [[ -n "$(running_agents)" ]]; then
    echo "Agents are still running:" >&2
    running_agents >&2
    return 1
  fi

  for dir in "${agent_dirs[@]}"; do
    if ! sudo test -e "$qcloud/$dir"; then
      sudo touch "$qcloud/$dir"
      sudo chattr +i "$qcloud/$dir"
    fi
  done
  sudo rm -rf /var/cache/ydeyes "$qcloud/onion_check.tgz" "$qcloud/onion.log"
  sudo rm -f /usr/local/bin/tat_agent /usr/bin/cagent_tools \
    /etc/systemd/system/tat_agent.service /usr/lib/systemd/system/nv_gpu_shutdown_pm.service \
    /etc/udev/rules.d/80-qcloud-nic.rules
  if [[ -f /etc/rc.local ]]; then
    sudo sed -i "\\#$qcloud/#d" /etc/rc.local
  fi
  sudo systemctl daemon-reload
  sudo systemctl mask tat_agent.service
  sudo udevadm control --reload
}

# Reject the provider's addresses for traffic entering from one zone.
block_from_zone() {
  local policy="$1" zone="$2" net rule
  if ! sudo firewall-cmd --permanent --policy="$policy" --list-all >/dev/null 2>&1; then
    sudo firewall-cmd --permanent --new-policy="$policy" >/dev/null
    sudo firewall-cmd --permanent --policy="$policy" --add-ingress-zone="$zone" >/dev/null
    sudo firewall-cmd --permanent --policy="$policy" --add-egress-zone=ANY >/dev/null
  fi
  for net in "${blocked_nets[@]}"; do
    rule="rule family=\"ipv4\" destination address=\"$net\" reject"
    if ! sudo firewall-cmd --permanent --policy="$policy" --query-rich-rule="$rule" >/dev/null 2>&1; then
      sudo firewall-cmd --permanent --policy="$policy" --add-rich-rule="$rule" >/dev/null
    fi
  done
}

block_endpoints() {
  block_from_zone "$policy" HOST
  # Docker creates this zone; its traffic is forwarded, so HOST misses it.
  if sudo firewall-cmd --permanent --zone=docker --list-all >/dev/null 2>&1; then
    block_from_zone "$container_policy" docker
  fi
  sudo firewall-cmd --reload >/dev/null

  local hosts_now
  hosts_now="$(sed "/^$hosts_begin\$/,/^$hosts_end\$/d" /etc/hosts)"
  {
    printf '%s\n' "$hosts_now"
    echo "$hosts_begin"
    blocked_hosts | sed 's/^/0.0.0.0 /'
    echo "$hosts_end"
  } | sudo tee /etc/hosts >/dev/null
}

preflight() {
  # shellcheck source=/dev/null
  [[ "$(. /etc/os-release && printf '%s' "$ID")" == "debian" ]] || {
    echo "Only tested on Debian." >&2
    exit 1
  }
  [[ -d "$qcloud" ]] || {
    echo "$qcloud not found; this is not a Tencent Cloud image." >&2
    exit 1
  }
  command -v firewall-cmd >/dev/null 2>&1 || {
    echo "firewalld is not installed." >&2
    exit 1
  }
  # The block would cut off a DHCP server inside the blocked range.
  local gateway
  gateway="$(ip -4 route show default | awk '{print $3; exit}')"
  if [[ -z "$gateway" || "$gateway" == 169.254.* ]]; then
    echo "Default gateway is '${gateway:-missing}'; refusing to block 169.254.0.0/16." >&2
    exit 1
  fi
}

case "$action" in
status) status_report ;;
apply)
  preflight
  echo "Removes the Tencent agents and blocks their endpoints. Make sure the"
  echo "provider's VNC console works and you know the root password first."
  confirm APPLY || exit 1
  backup
  replace_settings
  disable_vendor_data
  remove_agents
  block_endpoints
  echo
  status_report
  echo
  echo "Open a NEW login to check access, reboot, then run: $0 status"
  ;;
esac
