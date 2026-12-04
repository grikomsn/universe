#!/usr/bin/env bash
# Provision a Prized box and wire it into T3 Code as a linked environment, on this
# machine and on every other main machine in fleet/fleet.toml.
#
#   prized-t3.sh up NAME [options]    create + setup + install + attach here + attach peers
#   prized-t3.sh create NAME [options]
#   prized-t3.sh setup NAME [--agent A]...   hand agent sign-in + gh to the box (default: claude)
#   prized-t3.sh install NAME         T3 server on the box, as a service
#   prized-t3.sh attach NAME          connect the box here, tunnel it, link it in T3
#   prized-t3.sh detach NAME          unlink, stop the tunnel, forget the box here
#   prized-t3.sh peers                main machines other than this one: NAME REX_NODE
#   prized-t3.sh peers-attach NAME    attach on every peer, over rex (prints JSON)
#   prized-t3.sh peers-detach NAME
#   prized-t3.sh clone NAME REPO      clone REPO onto the box, register it; prints the path
#   prized-t3.sh status NAME
#   prized-t3.sh down NAME [--delete] detach everywhere, optionally delete the box
#
# create/up options: --tier T --auto-pause D --ttl D --environment E --region R
#
# The box's T3 server listens on its loopback (3773). On each attached machine a
# launchd agent (macOS) or systemd user unit (Linux) runs `prized proxy` to forward
# it to 127.0.0.1:<port>, and that machine's T3 links the address. Every
# subcommand is idempotent; `up` is safe to re-run.
set -euo pipefail

REMOTE_PORT=3773
PORT_BASE=37801
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/prized-t3"
UNIT_PREFIX="prized-t3-tunnel"
LABEL_PREFIX="dev.prized.t3-tunnel"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLEET_FILE="$REPO_DIR/fleet/fleet.toml"
# Where the repo lives on the other main machines.
PEER_SCRIPT='$HOME/.config/lnk/scripts/prized-t3.sh'
REX_SESSION="prized-t3"

log() {
  if [[ -t 2 ]]; then
    printf '\033[2m[prized-t3 %s]\033[0m %s\n' "$(hostname -s)" "$*" >&2
  else
    printf '[prized-t3 %s] %s\n' "$(hostname -s)" "$*" >&2
  fi
}
die() {
  printf 'prized-t3: %s\n' "$*" >&2
  exit 1
}

need() { command -v "$1" >/dev/null 2>&1 || die "missing $1 on PATH"; }

# Runs a command for at most SECONDS when a timeout tool exists (GNU timeout on Linux,
# gtimeout from coreutils on macOS), else as is.
bounded() {
  local seconds="$1" tool
  shift
  tool="$(type -P timeout || type -P gtimeout || true)"
  if [[ -n "$tool" ]]; then "$tool" "$seconds" "$@"; else "$@"; fi
}

# The t3 CLI: on PATH, or the newest standalone runtime the T3 service runs from.
t3() {
  local bin
  bin="$(type -P t3 || true)"
  if [[ -z "$bin" ]]; then
    bin="$(find "$HOME/.t3/runtime/versions" -mindepth 2 -maxdepth 2 -name t3 -type f 2>/dev/null | sort -V | tail -n 1)"
  fi
  [[ -n "$bin" ]] || die "no t3 CLI on PATH or under ~/.t3/runtime/versions"
  command "$bin" "$@"
}

box_exists() {
  prized ls --json 2>/dev/null | python3 -c '
import json, sys
name = sys.argv[1]
boxes = json.load(sys.stdin).get("boxes", [])
sys.exit(0 if any(b.get("hostname") == name for b in boxes) else 1)
' "$1"
}

# Runs a command on the box (wakes it when paused).
on_box() {
  local name="$1"
  shift
  prized exec "$name" --timeout 10m -- "$*"
}

cmd_create() {
  local name="$1"
  shift
  local args=()
  while (($#)); do
    case "$1" in
    --tier | --auto-pause | --ttl | --environment | --region)
      args+=("$1" "$2")
      shift 2
      ;;
    *) die "create: unknown option $1" ;;
    esac
  done
  if box_exists "$name"; then
    log "box $name exists; resuming if paused"
    prized box resume "$name" --wait >/dev/null 2>&1 || true
    return
  fi
  log "creating box $name"
  # --json keeps `box new` from making the box this machine's default config.
  prized box new "$name" --wait --json "${args[@]}" >/dev/null
}

# Whether the box has a config here: its own, or the default one when it was the first.
box_connected() {
  local dir="$HOME/.config/prized"
  [[ -f "$dir/boxes/$1.toml" ]] ||
    { [[ -f "$dir/config.toml" ]] && grep -qE "^name = ['\"]${1}['\"]" "$dir/config.toml"; }
}

# Connect the box here (a box with no other config becomes the default). No agents, no gh.
cmd_connect() {
  local name="$1"
  box_connected "$name" && return
  # A name stays bound to the box it first reached here; a box recreated under the
  # same name is refused until rebound. It is one of this account's boxes, so rebind.
  if [[ -f "$HOME/.config/prized/confirmed/$name" ]]; then
    prized box rebind "$name" >/dev/null 2>&1 || true
  fi
  log "connecting $name here"
  (cd "$HOME" && prized setup --box "$name" --non-interactive --no-agents --no-gh \
    --no-project --no-env --no-start --no-attach) >&2
}

cmd_setup() {
  local name="$1"
  shift
  local agents=()
  while (($#)); do
    case "$1" in
    --agent)
      agents+=(--agent "$2")
      shift 2
      ;;
    *) die "setup: unknown option $1" ;;
    esac
  done
  ((${#agents[@]})) || agents=(--agent claude)
  log "handing ${agents[*]//--agent /} + gh to $name"
  # Run from $HOME so setup never picks up the caller's folder as a project.
  (cd "$HOME" && prized setup --box "$name" --non-interactive "${agents[@]}" --gh \
    --no-project --no-env --no-start --no-attach) >&2
}

cmd_install() {
  local name="$1" version
  version="$(t3 --version | sed 's/^t3 v//')"
  log "installing T3 $version on $name"
  on_box "$name" "set -eu
    want='$version'
    have=\$(~/.local/bin/t3 --version 2>/dev/null | sed 's/^t3 v//' || true)
    if [ \"\$have\" != \"\$want\" ]; then
      curl -fsSL https://t3.codes/install.sh | T3CODE_VERSION=\"\$want\" sh >/dev/null
    fi
    mkdir -p ~/.t3/userdata
    f=~/.t3/userdata/settings.json
    [ -s \"\$f\" ] || echo '{}' > \"\$f\"
    python3 - \"\$f\" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p))
d.update(linkedEnvironmentsEnabled=True, workflowsEnabled=True)
json.dump(d, open(p, 'w'), indent=2)
PY
    if ! systemctl --user is-active --quiet t3code.service || [ \"\$have\" != \"\$want\" ]; then
      ~/.local/bin/t3 service install >/dev/null
    fi
    for _ in \$(seq 1 30); do
      curl -fsS -m 2 http://127.0.0.1:$REMOTE_PORT/.well-known/t3/environment >/dev/null 2>&1 && exit 0
      sleep 1
    done
    echo 'T3 server did not come up on $REMOTE_PORT' >&2
    exit 1" >&2
}

port_file() { printf '%s/%s.port' "$STATE_DIR" "$1"; }
plist_path() { printf '%s/Library/LaunchAgents/%s.%s.plist' "$HOME" "$LABEL_PREFIX" "$1"; }
unit_dir() { printf '%s/systemd/user' "${XDG_CONFIG_HOME:-$HOME/.config}"; }
# One template unit, prized-t3-tunnel@NAME, with each box's port in a state file.
unit_name() { printf '%s@%s.service' "$UNIT_PREFIX" "$1"; }
env_file() { printf '%s/%s.env' "$STATE_DIR" "$1"; }
tunnel_log() { printf '%s/tunnel-%s.log' "$STATE_DIR" "$1"; }

port_in_use() {
  if command -v lsof >/dev/null 2>&1; then
    lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1
  else
    grep -q . < <(ss -Htln "sport = :$1" 2>/dev/null)
  fi
}

local_port() {
  local name="$1" file port used
  file="$(port_file "$name")"
  if [[ -s "$file" ]]; then
    cat "$file"
    return
  fi
  mkdir -p "$STATE_DIR"
  used="$(cat "$STATE_DIR"/*.port 2>/dev/null || true)"
  port=$PORT_BASE
  while grep -qx "$port" <<<"$used" || port_in_use "$port"; do
    port=$((port + 1))
  done
  echo "$port" >"$file"
  echo "$port"
}

probe() { curl -fsS -m 3 "http://127.0.0.1:$1/.well-known/t3/environment" 2>/dev/null; }

start_tunnel_darwin() {
  local name="$1" port="$2" prized_bin="$3" plist label
  plist="$(plist_path "$name")"
  label="$LABEL_PREFIX.$name"
  mkdir -p "$(dirname "$plist")"
  cat >"$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key>
  <array>
    <string>$prized_bin</string>
    <string>proxy</string>
    <string>$name</string>
    <string>$REMOTE_PORT:$port</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
  <key>StandardOutPath</key><string>$(tunnel_log "$name")</string>
  <key>StandardErrorPath</key><string>$(tunnel_log "$name")</string>
</dict>
</plist>
EOF
  launchctl bootout "gui/$UID/$label" 2>/dev/null || true
  launchctl bootstrap "gui/$UID" "$plist"
}

start_tunnel_linux() {
  local name="$1" port="$2" prized_bin="$3" dir template wants unit
  dir="$(unit_dir)"
  template="$dir/$UNIT_PREFIX@.service"
  wants="$dir/default.target.wants"
  mkdir -p "$dir" "$wants"
  printf 'PRIZED_T3_PORT=%s\n' "$port" >"$(env_file "$name")"
  unit="[Unit]
Description=Prized tunnel to the T3 server on %i
After=network-online.target

[Service]
EnvironmentFile=$STATE_DIR/%i.env
ExecStart=$prized_bin proxy %i $REMOTE_PORT:\${PRIZED_T3_PORT}
Environment=PATH=$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin
Restart=always
RestartSec=10
StandardOutput=append:$STATE_DIR/tunnel-%i.log
StandardError=append:$STATE_DIR/tunnel-%i.log

[Install]
WantedBy=default.target"
  # systemd 259 can stop dispatching user jobs after reload -> stop -> reload
  # (systemd#44756), so reload only when the template is new or changed: starting,
  # stopping and enabling an instance of a loaded template needs no reload.
  if [[ ! -f "$template" ]] || [[ "$(cat "$template")" != "$unit" ]]; then
    printf '%s\n' "$unit" >"$template"
    bounded 20 systemctl --user daemon-reload 2>/dev/null || true
  fi
  # Enable by hand: `systemctl enable` reloads the manager.
  ln -sfn "$template" "$wants/$(unit_name "$name")"
  # Never wait on systemd jobs; the caller probes the port, which is what counts.
  bounded 20 systemctl --user restart --no-block "$(unit_name "$name")" 2>/dev/null ||
    log "systemctl reported an error starting $(unit_name "$name"); checking the port anyway"
}

cmd_tunnel() {
  local name="$1" port
  port="$(local_port "$name")"
  if ! probe "$port" >/dev/null; then
    log "starting tunnel 127.0.0.1:$port -> $name:$REMOTE_PORT"
    mkdir -p "$STATE_DIR"
    case "$(uname -s)" in
    Darwin) start_tunnel_darwin "$name" "$port" "$(command -v prized)" ;;
    Linux) start_tunnel_linux "$name" "$port" "$(command -v prized)" ;;
    *) die "tunnel: unsupported OS $(uname -s)" ;;
    esac
    local i
    for i in $(seq 1 60); do
      probe "$port" >/dev/null && break
      ((i == 60)) && die "tunnel: no T3 server at 127.0.0.1:$port (see $(tunnel_log "$name"))"
      sleep 1
    done
  fi
  echo "$port"
}

stop_tunnel() {
  local name="$1"
  case "$(uname -s)" in
  Darwin)
    launchctl bootout "gui/$UID/$LABEL_PREFIX.$name" 2>/dev/null || true
    rm -f "$(plist_path "$name")"
    ;;
  Linux)
    # No reload here (systemd#44756): drop the wants link, stop the instance.
    rm -f "$(unit_dir)/default.target.wants/$(unit_name "$name")" "$(env_file "$name")"
    bounded 20 systemctl --user stop --no-block "$(unit_name "$name")" >/dev/null 2>&1 || true
    # A per-box unit from before the template: stop it and remove its files.
    if [[ -f "$(unit_dir)/$UNIT_PREFIX-$name.service" ]]; then
      bounded 20 systemctl --user stop --no-block "$UNIT_PREFIX-$name.service" >/dev/null 2>&1 || true
      rm -f "$(unit_dir)/$UNIT_PREFIX-$name.service" "$(unit_dir)/default.target.wants/$UNIT_PREFIX-$name.service"
    fi
    # If the stop job is stuck behind others, end the proxy itself.
    pkill -f "prized proxy $name $REMOTE_PORT:" 2>/dev/null || true
    # A stop after a reload arms systemd#44756 for the next reload (by anything);
    # a reexec clears that state and also recovers an already stalled queue.
    bounded 30 systemctl --user daemon-reexec 2>/dev/null || true
    ;;
  esac
}

environment_id() {
  probe "$1" | python3 -c 'import json,sys; print(json.load(sys.stdin)["environmentId"])'
}

linked_status() {
  t3 environment list --json 2>/dev/null | python3 -c '
import json, sys
env = sys.argv[1]
for link in json.load(sys.stdin):
    if link.get("environmentId") == env:
        print(link.get("status", "")); break
' "$1"
}

cmd_link() {
  local name="$1" port env token
  port="$(local_port "$name")"
  probe "$port" >/dev/null || die "link: no tunnel on 127.0.0.1:$port; run: $0 tunnel $name"
  env="$(environment_id "$port")"
  if [[ "$(linked_status "$env")" == reachable ]]; then
    log "$name already linked ($env)"
    echo "$env"
    return
  fi
  log "pairing $name"
  token="$(on_box "$name" "\$HOME/.local/bin/t3 pair --label '$(hostname -s)' --ttl 10m" | sed -n 's/^Token: //p')"
  [[ -n "$token" ]] || die "link: t3 pair on $name printed no token"
  t3 environment link "http://127.0.0.1:$port" --pairing-code "$token" --access full-access >&2
  echo "$env"
}

cmd_attach() {
  local name="$1"
  cmd_connect "$name"
  cmd_tunnel "$name" >/dev/null
  cmd_link "$name"
}

# Forget the box's connection here, including a default config that points at it.
forget_box() {
  local name="$1" dir="$HOME/.config/prized"
  bounded 60 prized daemon uninstall --box "$name" >/dev/null 2>&1 || true
  rm -f "$dir/boxes/$name".{toml,token} "$dir/wg-$name.key" "$dir/certs/$name-cert.pub" \
    "$dir/confirmed/$name"
  if [[ -f "$dir/config.toml" ]] && grep -qE "^name = ['\"]${name}['\"]" "$dir/config.toml"; then
    bounded 60 prized daemon uninstall >/dev/null 2>&1 || true
    rm -f "$dir/config.toml" "$dir/agent.token"
  fi
}

cmd_detach() {
  local name="$1" port env
  port="$(local_port "$name")"
  if probe "$port" >/dev/null; then
    env="$(environment_id "$port")"
    log "unlinking $env"
    t3 environment unlink "$env" >&2 || true
  fi
  stop_tunnel "$name"
  rm -f "$(port_file "$name")"
  forget_box "$name"
}

# Main machines other than this one, as "machine rex-node" lines.
cmd_peers() {
  [[ -f "$FLEET_FILE" ]] || return 0
  python3 - "$FLEET_FILE" "$(hostname -s)" <<'PY'
import sys, tomllib
fleet = tomllib.load(open(sys.argv[1], "rb"))
me = sys.argv[2]
for name in fleet.get("fleet", {}).get("main", []):
    node = fleet.get("machines", {}).get(name, {}).get("rex-node")
    if name != me and node:
        print(name, node)
PY
}

# Runs this script with ARGS on a peer, in a background rex tab; prints its output.
on_peer() {
  local node="$1" out block status=0
  shift
  rex -S "$node" --timeout 30s session inspect "$REX_SESSION" >/dev/null 2>&1 ||
    rex -S "$node" --timeout 30s new "$REX_SESSION" >/dev/null
  out="$(bounded 900 rex -S "$node" --timeout 30s run -s "$REX_SESSION" --wait --keep-open --focus=false \
    --json --label "prized-t3 $*" -- bash -lc "bash $PEER_SCRIPT $*" 2>/dev/null)" || status=$?
  block="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["block_ids"][0])' <<<"$out" 2>/dev/null || true)"
  if [[ -n "$block" ]]; then
    rex -S "$node" --timeout 30s capture -s "$REX_SESSION" -b "$block" --trim 2>/dev/null | tail -n 5
    local window
    window="$(rex -S "$node" --timeout 30s block inspect -s "$REX_SESSION" "$block" --json 2>/dev/null |
      python3 -c 'import json,sys; print(json.load(sys.stdin)["block"]["window_id"])' 2>/dev/null || true)"
    [[ -z "$window" ]] || rex -S "$node" --timeout 30s window close -s "$REX_SESSION" "$window" >/dev/null 2>&1 || true
  fi
  return "$status"
}

peers_run() {
  local sub="$1" name="$2" machine node detail results=()
  if ! command -v rex >/dev/null 2>&1; then
    log "no rex here; skipping peers"
    echo '[]'
    return
  fi
  while read -r machine node; do
    [[ -n "$machine" ]] || continue
    log "$sub $name on $machine (rex $node)"
    if detail="$(on_peer "$node" "$sub" "$name" 2>&1)"; then
      results+=("$machine" ok "")
    else
      log "$sub on $machine failed: $(tail -n 1 <<<"$detail")"
      results+=("$machine" failed "$detail")
    fi
  done < <(cmd_peers)
  python3 -c '
import json, sys
a = sys.argv[1:]
print(json.dumps([{"machine": a[i], "status": a[i + 1], **({"detail": a[i + 2]} if a[i + 2] else {})} for i in range(0, len(a), 3)]))
' "${results[@]}"
}

cmd_clone() {
  local name="$1" repo="$2" dir
  dir="code/$(basename "${repo%.git}")"
  log "cloning $repo into ~/$dir on $name"
  on_box "$name" "set -eu
    if [ ! -d ~/$dir/.git ]; then
      mkdir -p ~/code
      case '$repo' in
        *://* | git@*) git clone '$repo' ~/$dir ;;
        *) gh repo clone '$repo' ~/$dir ;;
      esac
    fi
    ~/.local/bin/t3 project add ~/$dir >/dev/null 2>&1 || true
    cd ~/$dir && pwd" | tail -n 1
}

cmd_status() {
  local name="$1" port env=""
  port="$(local_port "$name")"
  if probe "$port" >/dev/null; then env="$(environment_id "$port")"; fi
  python3 -c '
import json, sys
name, port, env, status = sys.argv[1:5]
print(json.dumps({"box": name, "port": int(port), "environmentId": env or None, "link": status or None}))
' "$name" "$port" "$env" "$([[ -n "$env" ]] && linked_status "$env" || true)"
}

cmd_down() {
  local name="$1" delete=false
  [[ "${2:-}" == --delete ]] && delete=true
  peers_run detach "$name" >/dev/null
  cmd_detach "$name"
  if $delete; then
    log "deleting box $name"
    prized delete "$name" -y --missing-ok >&2
  fi
}

cmd_up() {
  local name="$1" create_args=() setup_args=()
  shift
  while (($#)); do
    case "$1" in
    --agent)
      setup_args+=("$1" "$2")
      shift 2
      ;;
    *)
      create_args+=("$1" "$2")
      shift 2
      ;;
    esac
  done
  cmd_create "$name" "${create_args[@]}"
  cmd_setup "$name" "${setup_args[@]}"
  cmd_install "$name"
  local env peers
  env="$(cmd_attach "$name")"
  peers="$(peers_run attach "$name")"
  python3 -c '
import json, sys
name, port, env, peers = sys.argv[1:5]
print(json.dumps({"box": name, "port": int(port), "environmentId": env, "peers": json.loads(peers)}))
' "$name" "$(local_port "$name")" "$env" "$peers"
}

main() {
  need prized
  need python3
  local sub="${1:-}"
  [[ -n "$sub" ]] || die "usage: $0 up|create|setup|install|attach|detach|peers|peers-attach|peers-detach|clone|status|down NAME"
  shift
  if [[ "$sub" == peers ]]; then
    cmd_peers
    return
  fi
  [[ -n "${1:-}" ]] || die "$sub: missing box NAME"
  case "$sub" in
  up | create | connect | setup | install | tunnel | link | attach | detach | status | down) "cmd_$sub" "$@" ;;
  peers-attach) peers_run attach "$1" ;;
  peers-detach) peers_run detach "$1" ;;
  clone)
    [[ -n "${2:-}" ]] || die "clone: missing REPO"
    cmd_clone "$1" "$2"
    ;;
  *) die "unknown subcommand $sub" ;;
  esac
}

main "$@"
