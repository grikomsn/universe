#!/usr/bin/env bash

set -euo pipefail

# packages.sh - install platform packages from the parity manifests.
#   Darwin: brew bundle --file=Brewfile
#   Fedora: sudo dnf install from Linuxfile
#   Debian: sudo apt-get install from Aptfile (server-sized)

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
os_name="$(uname -s)"

# Add a third-party apt repository unless its list file already exists.
add_apt_repo() {
  local name="$1" key_url="$2" repo="$3"
  local key="/etc/apt/keyrings/$name.asc" list="/etc/apt/sources.list.d/$name.list"
  [[ ! -e "$list" ]] || return 0
  sudo install -d -m 755 /etc/apt/keyrings
  curl -fsSL "$key_url" | sudo tee "$key" >/dev/null
  sudo chmod 644 "$key"
  echo "deb [arch=$(dpkg --print-architecture) signed-by=$key] $repo" | sudo tee "$list" >/dev/null
}

# Add a third-party dnf repository unless its repo file already exists. A
# failed download only skips that repository's packages.
add_dnf_repo() {
  local name="$1" url="$2" data
  local file="/etc/yum.repos.d/$name.repo"
  [[ ! -s "$file" ]] || return 0
  if data="$(curl -fsSL "$url")"; then
    printf '%s\n' "$data" | sudo tee "$file" >/dev/null
  else
    echo "warn: could not download $url" >&2
  fi
}

# Docker publishes ports on every address and past the firewall by default.
# Set this up before its first start: bind them to localhost, and let
# firewalld block the ones a container still asks to publish publicly.
keep_docker_private() {
  local conf="/etc/firewalld/firewalld.conf"
  if [[ ! -e /etc/docker/daemon.json ]]; then
    sudo install -d -m 755 /etc/docker
    sudo tee /etc/docker/daemon.json >/dev/null <<'EOF'
{
  "ip": "127.0.0.1",
  "default-network-opts": {
    "bridge": {
      "com.docker.network.bridge.host_binding_ipv4": "127.0.0.1"
    }
  }
}
EOF
  fi
  # Only root can read firewalld's config.
  if sudo grep -qs '^StrictForwardPorts=no' "$conf"; then
    sudo sed -i 's/^StrictForwardPorts=no/StrictForwardPorts=yes/' "$conf"
    if systemctl is-active --quiet firewalld; then
      sudo systemctl restart firewalld
    fi
  fi
}

# Let the user run docker without sudo.
join_docker_group() {
  if getent group docker >/dev/null; then
    sudo usermod -aG docker "$(id -un)"
  fi
}

# Claude Code's Linux subprocess sandbox (bubblewrap) binds
# /run/containerd/containerd.sock into the sandbox. containerd creates the
# directory 0711 root:root, which makes bwrap fail with "Can't mkdir parents
# ... Permission denied", so make it readable and keep it across reboots.
prepare_bwrap_containerd() {
  if ! command -v containerd >/dev/null 2>&1 && ! command -v dockerd >/dev/null 2>&1; then
    return 0
  fi
  printf 'd /run/containerd 0755 root root -\n' | sudo tee /etc/tmpfiles.d/99-claude-bwrap.conf >/dev/null
  if [[ -d /run/containerd ]]; then
    sudo chmod 0755 /run/containerd
  fi
}

case "$os_name" in
Darwin)
  command -v brew >/dev/null || {
    echo "brew not found" >&2
    exit 1
  }
  brew bundle --file="$repo/Brewfile"
  ;;
Linux)
  linuxfile="$repo/Linuxfile"
  [[ -f "$linuxfile" ]] || {
    echo "no Linuxfile at $linuxfile" >&2
    exit 1
  }
  if command -v dnf >/dev/null; then
    mapfile -t packages < <(grep -vE '^\s*(#|$)' "$linuxfile")
    ((${#packages[@]} > 0)) || {
      echo "no packages listed in $linuxfile" >&2
      exit 1
    }
    add_dnf_repo acli https://acli.atlassian.com/linux/rpm/acli.repo
    add_dnf_repo docker-ce https://download.docker.com/linux/fedora/docker-ce.repo
    # Leave an existing Docker alone: its containers may rely on public ports.
    if ! command -v dockerd >/dev/null; then
      keep_docker_private
    fi
    # dnf5 aborts the whole transaction on a single unknown name;
    # --skip-unavailable installs the resolvable ones and reports the rest.
    if ! sudo dnf install -y --skip-unavailable "${packages[@]}"; then
      echo "dnf install failed" >&2
      exit 1
    fi
    for package in "${packages[@]}"; do
      # By capability: some entries are virtual names (awscli, gnupg) or paths.
      if ! rpm -q --whatprovides "$package" >/dev/null; then
        echo "skipped (not in repos): $package" >&2
      fi
    done
    # Unlike Debian's packages, the rpm does not start the service.
    if command -v dockerd >/dev/null; then
      sudo systemctl enable --now docker
    fi
    join_docker_group
  elif command -v apt-get >/dev/null; then
    aptfile="$repo/Aptfile"
    # shellcheck source=/dev/null
    codename="$(. /etc/os-release && printf '%s' "$VERSION_CODENAME")"
    add_apt_repo docker https://download.docker.com/linux/debian/gpg \
      "https://download.docker.com/linux/debian $codename stable"
    add_apt_repo acli https://acli.atlassian.com/gpg/public-key.asc \
      "https://acli.atlassian.com/linux/deb stable main"
    keep_docker_private
    sudo apt-get update -q </dev/null
    # apt-get aborts on a single unknown name; install only the known ones.
    packages=()
    while IFS= read -r package; do
      if grep -q 'Candidate: [^(]' < <(apt-cache policy "$package"); then
        packages+=("$package")
      else
        echo "skipped (not in repos): $package" >&2
      fi
    done < <(grep -vE '^\s*(#|$)' "$aptfile")
    ((${#packages[@]} > 0)) || {
      echo "no installable packages listed in $aptfile" >&2
      exit 1
    }
    sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "${packages[@]}" </dev/null
    join_docker_group
    # Debian renames these binaries; restore the upstream names.
    mkdir -p "$HOME/.local/bin"
    for pair in batcat:bat fdfind:fd; do
      if [[ -x "/usr/bin/${pair%%:*}" ]]; then
        ln -sf "/usr/bin/${pair%%:*}" "$HOME/.local/bin/${pair##*:}"
      fi
    done
  else
    echo "neither dnf nor apt-get found; unsupported Linux." >&2
    exit 1
  fi
  prepare_bwrap_containerd
  ;;
*)
  echo "unsupported platform: $os_name" >&2
  exit 1
  ;;
esac
