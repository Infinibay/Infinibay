#!/usr/bin/env bash
set -euo pipefail
export PATH="${PATH}:/usr/sbin:/sbin"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CURRENT_USER="${USER:-$(id -un)}"
ENV_FILE="${ROOT_DIR}/.env"
ENV_EXAMPLE="${ROOT_DIR}/.env.example"
RELEASE_MANIFEST="${ROOT_DIR}/release-manifest.json"
INFINIBAY_RELEASE_VERSION="dev"
if [[ -f "${ROOT_DIR}/VERSION" ]]; then
  INFINIBAY_RELEASE_VERSION="$(tr -d '[:space:]' < "${ROOT_DIR}/VERSION")"
fi

MODE=""
USE_GPU=false
GPU_EXPLICIT=false
DO_BUILD=""
RUN_PREFLIGHT=true
AUTO_YES=false
IS_UPGRADE=false
DO_FETCH=false
DO_BUILD_FROM_SOURCE=false
ADMIN_EXPLICIT=false
if [[ -n "${INFINIBAY_ADMIN_EMAIL:-}" || -n "${INFINIBAY_ADMIN_PASSWORD:-}" ]]; then
  ADMIN_EXPLICIT=true
fi

# Initial Super Admin account (seeded automatically on empty database)
ADMIN_EMAIL="${INFINIBAY_ADMIN_EMAIL:-}"
ADMIN_PASSWORD="${INFINIBAY_ADMIN_PASSWORD:-}"
ADMIN_FIRST_NAME="${INFINIBAY_ADMIN_FIRST_NAME:-}"
ADMIN_LAST_NAME="${INFINIBAY_ADMIN_LAST_NAME:-}"
ADMIN_ALLOW_WEAK=false
ADMIN_PASSWORD_GENERATED=false
SEED_RAN=false

# HA mode flags
HA_MODE=false
HA_ACTION=""
HA_VIP=""
HA_INTERFACE=""
HA_SHARED_STORAGE=""
HA_ROLE=""
HA_TOKEN="${INFINIBAY_JOIN_TOKEN:-}"
HA_TOKEN_FILE=""
HA_BUNDLE_FILE=""
HA_NODE_IP=""
HA_NODE_NAME=""
HA_WATCHDOG=false
HA_ETCD_PEERS=""
HA_PATRONI_NODES=""
HA_UNICAST_PEERS=""

# Colors (disabled if stdout is not a TTY)
if [[ -t 1 ]]; then
  C_RESET='\033[0m'
  C_BOLD='\033[1m'
  C_RED='\033[0;31m'
  C_GREEN='\033[0;32m'
  C_YELLOW='\033[1;33m'
  C_BLUE='\033[0;34m'
else
  C_RESET='' C_BOLD='' C_RED='' C_GREEN='' C_YELLOW='' C_BLUE=''
fi

info() { echo -e "  ${C_BLUE}[INFO]${C_RESET} $*"; }
ok()   { echo -e "  ${C_GREEN}[OK]${C_RESET}   $*"; }
warn() { echo -e "  ${C_YELLOW}[WARN]${C_RESET} $*" >&2; }
err()  { echo -e "  ${C_RED}[ERR]${C_RESET}  $*" >&2; }

usage() {
  cat <<EOF
Infinibay Enterprise Initializer (Docker Compose — Production & Development)

Usage / Uso: ./infinibay-init.sh [options]

Options:
  --prod            Production mode — optimized built containers (docker-compose.yml)
  --dev             Development mode — live hot-reload (nodemon + Next.js HMR)
  --upgrade         Upgrade an existing installation (checks legacy volumes, rebuilds & restarts)
  --fetch           Clone/checkout exact component git tags from release-manifest.json before starting
  --gpu             Enable GPU acceleration (InfiniGPU + Helios; auto-enabled when GPU detected)
  --no-gpu          Force CPU-only mode even if a hardware GPU is detected
  --build           Force rebuilding Docker images before starting
  --no-build        Skip building Docker images before starting
  --build-from-source Compile Demantoid, Hyperion VMM, Agent, Helios guest stack, and infinigpu-diag from source
  --no-preflight    Skip running production-preflight after startup
  --admin-email <e> Optional: pre-seed initial Super Admin (otherwise created in browser at /setup)
  --admin-password <p> Optional: pre-seed initial Super Admin password (min 8 chars)
  --admin-first-name <n> Initial Super Admin first name (default: Admin)
  --admin-last-name <n>  Initial Super Admin last name (default: User)
  -y, --yes         Non-interactive mode (auto-accept missing package installs; defaults to --prod)
  -V, --version     Show Infinibay release version and component manifest status
  -h, --help        Show this help message

High Availability (HA) Options:
  --ha                          Enable High Availability (multi-node) deployment mode
  --init                        Initialize the first HA Control Plane node (VIP MASTER, Patroni primary, etcd 1/3)
  --join <vip>                  Join an existing HA cluster at <vip>
  --vip <ip>                    Floating VRRP Virtual IP for the Control Plane (required with --init)
  --interface <iface>           Network interface for Keepalived VRRP (required with --init / control-plane join)
  --shared-storage <path>       Mounted NFSv4.2/shared storage path (disks, ISOs, CA, Caddy certs, backups)
  --role <role>                 Node role for --join: control-plane | witness | compute
  --token <token>               Cluster join token (or use --token-file / INFINIBAY_JOIN_TOKEN env var)
  --token-file <path>           Read cluster join token from file (avoids exposing token in ps/history)
  --bundle <path>               Path to encrypted cluster-bootstrap.enc (for witness join without shared NFS)
  --node-ip <ip>                Host LAN IP address advertised to peers (auto-detected if omitted)
  --node-name <name>            Cluster node name (defaults to hostname)
  --unicast-peers <ips>         Comma-separated Keepalived VRRP unicast peer IPs (for VLANs blocking multicast)
  --etcd-peers <list>           Optional comma-separated etcd initial cluster peers (name=http://ip:2380,...)
  --patroni-nodes <list>        Optional comma-separated Patroni host IPs for HAProxy
  --watchdog                    Mount /dev/watchdog into Compute Agent for kernel-level fencing

HA Examples:
  ./infinibay-init.sh --ha --init --vip 10.0.10.50 --interface eth0 --shared-storage /mnt/infinibay-nfs
  ./infinibay-init.sh --ha --join 10.0.10.50 --role control-plane --interface eth0 --shared-storage /mnt/infinibay-nfs --token <TOKEN>
  ./infinibay-init.sh --ha --join 10.0.10.50 --role witness --token <TOKEN>
  ./infinibay-init.sh --ha --join 10.0.10.50 --role compute --shared-storage /mnt/infinibay-nfs --token <TOKEN> [--gpu]
EOF
}

require_arg() {
  local opt="$1"
  local count="$2"
  if [[ "$count" -lt 2 ]]; then
    err "Option ${opt} requires a value."
    usage >&2
    exit 1
  fi
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --prod) MODE="prod"; shift ;;
    --dev) MODE="dev"; shift ;;
    --upgrade) IS_UPGRADE=true; [[ -z "$MODE" ]] && MODE="prod"; [[ -z "$DO_BUILD" ]] && DO_BUILD="true"; shift ;;
    --fetch) DO_FETCH=true; shift ;;
    --gpu) USE_GPU=true; GPU_EXPLICIT=true; shift ;;
    --no-gpu) USE_GPU=false; GPU_EXPLICIT=true; shift ;;
    --build) DO_BUILD="true"; shift ;;
    --no-build) DO_BUILD="false"; shift ;;
    --build-from-source) DO_BUILD_FROM_SOURCE=true; shift ;;
    --no-preflight) RUN_PREFLIGHT=false; shift ;;
    --admin-email) require_arg "$1" "$#"; ADMIN_EMAIL="$2"; ADMIN_EXPLICIT=true; shift 2 ;;
    --admin-password) require_arg "$1" "$#"; ADMIN_PASSWORD="$2"; ADMIN_EXPLICIT=true; shift 2 ;;
    --admin-first-name) require_arg "$1" "$#"; ADMIN_FIRST_NAME="$2"; shift 2 ;;
    --admin-last-name) require_arg "$1" "$#"; ADMIN_LAST_NAME="$2"; shift 2 ;;
    -y|--yes) AUTO_YES=true; shift ;;
    --ha) HA_MODE=true; shift ;;
    --init) HA_ACTION="init"; shift ;;
    --join) require_arg "$1" "$#"; HA_ACTION="join"; HA_VIP="$2"; shift 2 ;;
    --vip) require_arg "$1" "$#"; HA_VIP="$2"; shift 2 ;;
    --interface) require_arg "$1" "$#"; HA_INTERFACE="$2"; shift 2 ;;
    --shared-storage) require_arg "$1" "$#"; HA_SHARED_STORAGE="$2"; shift 2 ;;
    --role) require_arg "$1" "$#"; HA_ROLE="$2"; shift 2 ;;
    --token) require_arg "$1" "$#"; HA_TOKEN="$2"; shift 2 ;;
    --token-file) require_arg "$1" "$#"; HA_TOKEN_FILE="$2"; shift 2 ;;
    --bundle) require_arg "$1" "$#"; HA_BUNDLE_FILE="$2"; shift 2 ;;
    --node-ip) require_arg "$1" "$#"; HA_NODE_IP="$2"; shift 2 ;;
    --node-name) require_arg "$1" "$#"; HA_NODE_NAME="$2"; shift 2 ;;
    --unicast-peers) require_arg "$1" "$#"; HA_UNICAST_PEERS="$2"; shift 2 ;;
    --etcd-peers) require_arg "$1" "$#"; HA_ETCD_PEERS="$2"; shift 2 ;;
    --patroni-nodes) require_arg "$1" "$#"; HA_PATRONI_NODES="$2"; shift 2 ;;
    --watchdog) HA_WATCHDOG=true; shift ;;
    -V|--version)
      if [[ -x "${ROOT_DIR}/scripts/release.sh" && -f "$RELEASE_MANIFEST" ]]; then
        "${ROOT_DIR}/scripts/release.sh" status
      else
        echo "Infinibay v${INFINIBAY_RELEASE_VERSION}"
      fi
      exit 0
      ;;
    -h|--help) usage; exit 0 ;;
    *) err "Unknown option: $1"; usage >&2; exit 1 ;;
  esac
done

validate_ipv4() {
  local ip="$1"
  [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
  local IFS='.'
  local octets=($ip)
  for o in "${octets[@]}"; do
    [[ "$o" =~ ^(0|[1-9][0-9]*)$ ]] || return 1
    (( 10#$o >= 0 && 10#$o <= 255 )) || return 1
  done
  return 0
}

if [[ -n "$HA_TOKEN_FILE" ]]; then
  if [[ ! -r "$HA_TOKEN_FILE" ]]; then
    err "Cannot read --token-file '${HA_TOKEN_FILE}'."
    exit 1
  fi
  HA_TOKEN="$(tr -d '\r\n' < "$HA_TOKEN_FILE")"
fi

if [[ "$HA_MODE" == "true" ]]; then
  MODE="prod"
  if [[ -z "$HA_ACTION" ]]; then
    err "--ha requires either --init or --join <vip>."
    usage >&2
    exit 1
  fi
  if [[ "$HA_ACTION" == "init" ]]; then
    if [[ -z "$HA_VIP" ]] || ! validate_ipv4 "$HA_VIP"; then
      err "--ha --init requires a valid IPv4 --vip <ip>."
      exit 1
    fi
    if [[ -z "$HA_INTERFACE" ]]; then
      err "--ha --init requires --interface <iface>."
      exit 1
    fi
    if [[ -z "$HA_SHARED_STORAGE" ]]; then
      err "--ha --init requires --shared-storage <path>."
      exit 1
    fi
    HA_ROLE="control-plane"
  elif [[ "$HA_ACTION" == "join" ]]; then
    if [[ -z "$HA_VIP" ]]; then
      err "--ha --join requires <vip>."
      exit 1
    fi
    if [[ -z "$HA_ROLE" ]]; then
      err "--ha --join requires --role control-plane|witness|compute."
      exit 1
    fi
    case "$HA_ROLE" in
      control-plane|witness|compute) ;;
      *) err "Invalid --role '${HA_ROLE}'. Must be one of: control-plane, witness, compute."; exit 1 ;;
    esac
    if [[ -z "$HA_TOKEN" ]]; then
      err "--ha --join requires --token <token>, --token-file <path>, or INFINIBAY_JOIN_TOKEN env var."
      exit 1
    fi
    if [[ "$HA_ROLE" == "control-plane" && -z "$HA_INTERFACE" ]]; then
      err "--ha --join --role control-plane requires --interface <iface>."
      exit 1
    fi
    if [[ ("$HA_ROLE" == "control-plane" || "$HA_ROLE" == "compute") && -z "$HA_SHARED_STORAGE" ]]; then
      err "--ha --join --role ${HA_ROLE} requires --shared-storage <path>."
      exit 1
    fi
  fi
  if [[ -n "$HA_NODE_IP" ]] && ! validate_ipv4 "$HA_NODE_IP"; then
    err "Invalid IPv4 address for --node-ip: ${HA_NODE_IP}"
    exit 1
  fi
fi

# ---------------------------------------------------------------------------
# Helpers: distro detection, sudo wrapper, interactive prompts
# ---------------------------------------------------------------------------
PKG_MANAGER=""
detect_pkg_manager() {
  if command -v apt-get >/dev/null 2>&1; then
    PKG_MANAGER="apt"
  elif command -v dnf >/dev/null 2>&1; then
    PKG_MANAGER="dnf"
  elif command -v pacman >/dev/null 2>&1; then
    PKG_MANAGER="pacman"
  else
    PKG_MANAGER=""
  fi
}

run_root() {
  if [[ $EUID -eq 0 ]]; then
    "$@"
  elif [[ -t 0 ]]; then
    sudo "$@"
  else
    sudo -n "$@"
  fi
}

confirm_prompt() {
  local question="$1"
  local default="${2:-Y}"
  if [[ "$AUTO_YES" == "true" ]]; then
    return 0
  fi
  if [[ ! -t 0 ]]; then
    [[ "$default" == "Y" ]] && return 0 || return 1
  fi
  local hint="[Y/n]"
  [[ "$default" == "N" ]] && hint="[y/N]"
  local reply=""
  read -r -p "  ${question} ${hint} " reply
  reply="${reply:-$default}"
  [[ "$reply" =~ ^[Yy]$ ]]
}

APT_UPDATED=false
install_system_packages() {
  local label="$1"
  local apt_pkgs="$2"
  local dnf_pkgs="$3"
  local pacman_pkgs="$4"

  if [[ -z "$PKG_MANAGER" ]]; then
    warn "No supported package manager detected (apt/dnf/pacman). Please install ${label} manually."
    return 1
  fi

  if ! confirm_prompt "Missing ${label}. Install it now?" "Y"; then
    warn "Skipped installing ${label}."
    return 1
  fi

  case "$PKG_MANAGER" in
    apt)
      if [[ "$APT_UPDATED" != "true" ]]; then
        run_root apt-get update -qq
        APT_UPDATED=true
      fi
      # shellcheck disable=SC2086
      run_root apt-get install -y $apt_pkgs
      ;;
    dnf)
      # shellcheck disable=SC2086
      run_root dnf install -y $dnf_pkgs
      ;;
    pacman)
      # shellcheck disable=SC2086
      run_root pacman -S --noconfirm --needed $pacman_pkgs
      ;;
  esac
}

install_docker_engine() {
  if [[ -z "$PKG_MANAGER" ]]; then
    warn "No supported package manager detected (apt/dnf/pacman). Please install Docker Engine manually."
    return 1
  fi
  if ! confirm_prompt "Missing docker. Install it now?" "Y"; then
    warn "Skipped installing docker."
    return 1
  fi
  case "$PKG_MANAGER" in
    apt)
      if [[ "$APT_UPDATED" != "true" ]]; then
        run_root apt-get update -qq
        APT_UPDATED=true
      fi
      run_root apt-get install -y docker.io
      ;;
    dnf)
      run_root dnf install -y docker-ce docker-ce-cli containerd.io \
        || run_root dnf install -y moby-engine
      ;;
    pacman)
      run_root pacman -S --noconfirm --needed docker docker-compose docker-buildx
      ;;
  esac
}

install_docker_compose_v2() {
  if [[ -z "$PKG_MANAGER" ]]; then
    warn "No supported package manager detected (apt/dnf/pacman). Please install Docker Compose v2 manually."
    return 1
  fi
  if ! confirm_prompt "Missing docker compose (v2 plugin). Install it now?" "Y"; then
    warn "Skipped installing docker compose (v2 plugin)."
    return 1
  fi
  case "$PKG_MANAGER" in
    apt)
      if [[ "$APT_UPDATED" != "true" ]]; then
        run_root apt-get update -qq
        APT_UPDATED=true
      fi
      run_root apt-get install -y docker-compose-plugin \
        || run_root apt-get install -y docker-compose-v2 docker-buildx
      ;;
    dnf)
      run_root dnf install -y docker-compose-plugin \
        || run_root dnf install -y moby-engine docker-compose
      ;;
    pacman)
      run_root pacman -S --noconfirm --needed docker docker-compose docker-buildx
      ;;
  esac
}

has_shared_lib() {
  local pkg_name="$1"
  local so_pattern="$2"
  if command -v pkg-config >/dev/null 2>&1 && pkg-config --exists "$pkg_name" 2>/dev/null; then
    return 0
  fi
  if command -v ldconfig >/dev/null 2>&1 && ldconfig -p 2>/dev/null | grep -q "$so_pattern"; then
    return 0
  fi
  return 1
}

# ---------------------------------------------------------------------------
# Mode Selection (Interactive if neither --prod nor --dev was passed)
# ---------------------------------------------------------------------------
if [[ -z "$MODE" ]]; then
  if [[ "$AUTO_YES" == "true" || ! -t 0 ]]; then
    MODE="prod"
  else
    echo -e "${C_BOLD}Infinibay Initializer — Select Deployment Mode:${C_RESET}"
    echo "  1) Production  — Optimized built containers (docker-compose.yml)"
    echo "  2) Development — Live hot-reload with nodemon + Next.js HMR (docker-compose.dev.yml)"
    echo ""
    read -r -p "Select mode [1/2] (default: 1): " mode_choice
    case "${mode_choice:-1}" in
      1|prod|production) MODE="prod" ;;
      2|dev|development) MODE="dev" ;;
      *) err "Invalid selection: ${mode_choice}"; exit 1 ;;
    esac
  fi
fi

# Default build behavior: build in prod, skip full rebuild in dev unless --build passed
if [[ -z "$DO_BUILD" ]]; then
  if [[ "$MODE" == "prod" ]]; then
    DO_BUILD="true"
  else
    DO_BUILD="false"
  fi
fi

# Auto-enable GPU mode (InfiniGPU + Helios) whenever a hardware GPU is present,
# unless --no-gpu was passed or joining as a quorum witness node.
if [[ "$HA_ROLE" == "witness" ]]; then
  USE_GPU=false
elif [[ "$GPU_EXPLICIT" != "true" ]]; then
  if [[ -d /dev/dri ]] && (ls /dev/dri/renderD* >/dev/null 2>&1 || nvidia-smi -L >/dev/null 2>&1); then
    if [[ "$AUTO_YES" != "true" && -t 0 ]]; then
      if confirm_prompt "Hardware GPU detected. Enable InfiniGPU + Helios GPU acceleration (--gpu)?" "Y"; then
        USE_GPU=true
      fi
    else
      USE_GPU=true
      ok "Hardware GPU detected — auto-enabling InfiniGPU + Helios GPU stack (--no-gpu to disable)"
    fi
  fi
fi

echo ""
echo -e "${C_BOLD}==> Infinibay v${INFINIBAY_RELEASE_VERSION} | Mode: ${MODE^^} | GPU: ${USE_GPU} | Build: ${DO_BUILD}${C_RESET}"
echo ""

# ---------------------------------------------------------------------------
# Step 1: Comprehensive Prerequisite Checker
# ---------------------------------------------------------------------------
echo "==> 1/7 Checking host prerequisites..."
detect_pkg_manager

# Determine whether scripts/release.sh fetch will be needed so git/python3 are checked first
NEED_RELEASE_FETCH=false
if [[ -f "$RELEASE_MANIFEST" && -x "${ROOT_DIR}/scripts/release.sh" ]]; then
  if [[ "$DO_FETCH" == "true" || ! -d "${ROOT_DIR}/backend" || ! -d "${ROOT_DIR}/frontend" || ! -d "${ROOT_DIR}/core" ]]; then
    NEED_RELEASE_FETCH=true
  fi
fi

# 1a. curl, openssl (and git, python3 when release.sh fetch or source build is needed)
REQUIRED_TOOLS=("curl:curl:curl:curl" "openssl:openssl:openssl:openssl")
if [[ "$NEED_RELEASE_FETCH" == "true" ]]; then
  REQUIRED_TOOLS+=("git:git:git:git" "python3:python3:python3:python")
elif [[ "$DO_BUILD_FROM_SOURCE" == "true" ]]; then
  REQUIRED_TOOLS+=("git:git:git:git")
fi

for pair in "${REQUIRED_TOOLS[@]}"; do
  IFS=':' read -r bin apt_p dnf_p pac_p <<< "$pair"
  if command -v "$bin" >/dev/null 2>&1; then
    ok "${bin} available"
  else
    install_system_packages "$bin" "$apt_p" "$dnf_p" "$pac_p" || true
    if ! command -v "$bin" >/dev/null 2>&1; then
      err "Required tool '${bin}' is still missing. Please install it and re-run."
      exit 1
    fi
    ok "${bin} installed"
  fi
done

# Initial Super Admin credentials (generated only after openssl is verified above):
# By default, the Super Admin account is created in the browser at /setup (no redundant CLI prompt).
# Headless/CI automation can still pre-seed an admin explicitly via --admin-email / --admin-password.
if [[ "$ADMIN_EXPLICIT" == "true" ]]; then
  ADMIN_EMAIL="${ADMIN_EMAIL:-admin@infinibay.local}"
  ADMIN_FIRST_NAME="${ADMIN_FIRST_NAME:-Admin}"
  ADMIN_LAST_NAME="${ADMIN_LAST_NAME:-User}"
  if [[ -z "$ADMIN_PASSWORD" ]]; then
    ADMIN_PASSWORD="$(openssl rand -base64 18 | tr -dc 'A-Za-z0-9' | head -c 16)"
    ADMIN_PASSWORD_GENERATED=true
  elif [[ ${#ADMIN_PASSWORD} -lt 8 || "$ADMIN_PASSWORD" == "password" ]]; then
    ADMIN_ALLOW_WEAK=true
  fi
fi

# Sync component repositories from release-manifest.json if requested or missing
if [[ "$NEED_RELEASE_FETCH" == "true" ]]; then
  RELEASE_FETCH_ENV=()
  if [[ "$DO_BUILD_FROM_SOURCE" == "true" ]]; then
    RELEASE_FETCH_ENV=(env INFINIBAY_SKIP_PREBUILT_FETCH=1)
  fi
  if [[ "$DO_FETCH" == "true" ]]; then
    info "Syncing component repositories to exact tags from release-manifest.json..."
    "${RELEASE_FETCH_ENV[@]}" "${ROOT_DIR}/scripts/release.sh" fetch
  elif [[ ! -d "${ROOT_DIR}/backend" || ! -d "${ROOT_DIR}/frontend" || ! -d "${ROOT_DIR}/core" ]]; then
    if confirm_prompt "Component source directories are missing. Fetch exact tags from release-manifest.json now?" "Y"; then
      "${RELEASE_FETCH_ENV[@]}" "${ROOT_DIR}/scripts/release.sh" fetch
    else
      err "Component directories (backend/, frontend/, core/) are required. Run './scripts/release.sh fetch' or download a release tarball."
      exit 1
    fi
  fi
fi

# 1b. Docker Engine
if command -v docker >/dev/null 2>&1; then
  ok "docker available ($(docker --version 2>/dev/null | head -n1))"
else
  install_docker_engine || true
  if ! command -v docker >/dev/null 2>&1; then
    err "Required tool 'docker' is missing. Install Docker Engine and re-run."
    exit 1
  fi
  if command -v systemctl >/dev/null 2>&1; then
    run_root systemctl enable --now docker >/dev/null 2>&1 || true
  fi
  ok "docker installed"
fi

# 1c. Docker Compose v2 plugin
if docker compose version >/dev/null 2>&1; then
  ok "docker compose v2 available ($(docker compose version --short 2>/dev/null || echo 'v2'))"
else
  install_docker_compose_v2 || true
  if ! docker compose version >/dev/null 2>&1; then
    err "'docker compose' v2 plugin is not available. Please install it and re-run."
    exit 1
  fi
  ok "docker compose v2 installed"
fi

# 1d. Docker daemon reachability & user group membership
DOCKER_CMD=(docker)
if ! docker info >/dev/null 2>&1; then
  if [[ $EUID -ne 0 ]] && ! id -nG "$CURRENT_USER" 2>/dev/null | grep -qw docker; then
    warn "User '${CURRENT_USER}' is not in the 'docker' group."
    if confirm_prompt "Add '${CURRENT_USER}' to the 'docker' group now?" "Y"; then
      run_root usermod -aG docker "$CURRENT_USER" || true
      warn "Added '${CURRENT_USER}' to 'docker'. You will need to log out and back in for it to apply without sudo."
    fi
  fi
  if run_root docker info >/dev/null 2>&1; then
    DOCKER_CMD=(sudo docker)
    info "Using 'sudo docker' for this session."
  else
    err "Cannot connect to Docker daemon. Ensure the docker service is running (sudo systemctl start docker)."
    exit 1
  fi
fi

# 1e. KVM & kvm group
if [[ -e /dev/kvm ]]; then
  ok "/dev/kvm available"
  if [[ $EUID -ne 0 ]] && getent group kvm >/dev/null 2>&1 && ! id -nG "$CURRENT_USER" 2>/dev/null | grep -qw kvm; then
    warn "User '${CURRENT_USER}' is not in the 'kvm' group."
    if confirm_prompt "Add '${CURRENT_USER}' to the 'kvm' group now?" "Y"; then
      run_root usermod -aG kvm "$CURRENT_USER" || true
      ok "Added '${CURRENT_USER}' to 'kvm' group (re-login recommended)."
    fi
  fi
else
  warn "/dev/kvm does not exist. VMs will run without KVM hardware acceleration (enable VT-x/AMD-V in BIOS)."
fi

# 1f. Required & optional kernel modules (tun, br_netfilter, vhost_net, vhost_vsock; plus udmabuf when --gpu)
load_kernel_module() {
  local mod="$1"
  local dev_check="${2:-}"
  local hint="${3:-}"
  if [[ -n "$dev_check" && -e "$dev_check" ]]; then
    ok "${dev_check} available"
    return 0
  fi
  if [[ -d "/sys/module/${mod}" ]]; then
    ok "kernel module ${mod} loaded"
    return 0
  fi
  if command -v modprobe >/dev/null 2>&1; then
    info "Attempting to load kernel module ${mod}..."
    if [[ $EUID -eq 0 ]]; then
      if modprobe "$mod" 2>/dev/null; then
        ok "kernel module ${mod} loaded"
        return 0
      fi
    elif sudo -n modprobe "$mod" 2>/dev/null; then
      ok "kernel module ${mod} loaded"
      return 0
    elif [[ -t 0 ]]; then
      if confirm_prompt "Kernel module '${mod}' is not loaded. Load it now with sudo?" "Y"; then
        if sudo modprobe "$mod"; then
          ok "kernel module ${mod} loaded"
          return 0
        fi
      fi
    fi
  fi
  if [[ -n "$hint" ]]; then
    warn "Could not load kernel module '${mod}'. ${hint}"
  fi
}

load_kernel_module "tun" "/dev/net/tun" "Run 'sudo modprobe tun' so VMs can attach TAP networking."
load_kernel_module "br_netfilter" "" "Run 'sudo modprobe br_netfilter' if department networks require DHCP."
load_kernel_module "vhost_net" "/dev/vhost-net" "Optional: VM virtio-net will fall back to userspace."
load_kernel_module "vhost_vsock" "/dev/vhost-vsock" "Optional: HyperBus/Helios AF_VSOCK transport requires vhost_vsock."

# 1g. Optional GPU detection & multi-vendor overlay generation (NVIDIA / AMD / Intel)
if nvidia-smi -L >/dev/null 2>&1; then
  GPU_NAME="$(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | head -n1 || echo 'NVIDIA GPU')"
  ok "NVIDIA GPU detected: ${GPU_NAME}"
elif ls /dev/dri/renderD* >/dev/null 2>&1; then
  ok "DRM GPU render node detected ($(ls /dev/dri/renderD* 2>/dev/null | tr '\n' ' ' | sed 's/ $//'))"
else
  info "No hardware GPU detected (standard CPU/KVM mode)"
fi

if [[ "$USE_GPU" == "true" ]]; then
  if [[ -d /dev/dri ]]; then
    RENDER_COUNT="$(find /dev/dri -maxdepth 1 -name 'renderD*' 2>/dev/null | wc -l)"
    ok "/dev/dri available (${RENDER_COUNT} render node(s))"
  else
    err "--gpu requested, but /dev/dri does not exist on this host."
    exit 1
  fi

  load_kernel_module "udmabuf" "/dev/udmabuf" "Optional: VirGL Venus blob resources use /dev/udmabuf when available."

  if [[ "$HA_MODE" != "true" ]]; then
    if [[ -x "${ROOT_DIR}/scripts/generate-gpu-overlay.sh" ]]; then
      info "Generating host-specific multi-vendor GPU overlay (docker-compose.gpu.local.yml)..."
      "${ROOT_DIR}/scripts/generate-gpu-overlay.sh"
      if [[ -c /dev/nvidiactl ]]; then
        ok "Generated NVIDIA GPU overlay and staged host NVIDIA libraries"
      else
        ok "Generated Mesa/DRM (AMD/Intel) GPU overlay"
      fi
    else
      warn "scripts/generate-gpu-overlay.sh not found; GPU overlay will use defaults."
    fi
  fi

  # Optional workstation udev rules for native infinigpu-client USB redirection
  if [[ -f /etc/udev/rules.d/70-infinigpu-usb.rules ]]; then
    ok "InfiniGPU USB redirection udev rules installed"
  elif [[ "$AUTO_YES" != "true" && -t 0 && -x "${ROOT_DIR}/infinigpu/scripts/install-usb-udev-rules.sh" ]]; then
    if confirm_prompt "Also install USB redirection udev rules for running the desktop viewer on this same machine?" "N"; then
      "${ROOT_DIR}/infinigpu/scripts/install-usb-udev-rules.sh" || warn "Could not install USB udev rules; run ./infinigpu/scripts/install-usb-udev-rules.sh manually later."
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Step 2: Prepare .env with cryptographically secure secrets
# ---------------------------------------------------------------------------
echo "==> 2/7 Preparing .env with secure secrets..."

if [[ ! -f "$ENV_FILE" ]]; then
  if [[ -f "$ENV_EXAMPLE" ]]; then
    cp "$ENV_EXAMPLE" "$ENV_FILE"
    info "Initialized .env from .env.example"
  else
    touch "$ENV_FILE"
  fi
fi
chmod 600 "$ENV_FILE"

write_env_key_literal() {
  local key="$1"
  local val="$2"
  local tmp="${ENV_FILE}.tmp.$$"
  VAL="$val" awk -v k="$key" '
    BEGIN { replaced = 0; v = ENVIRON["VAL"] }
    $0 ~ "^[[:space:]]*" k "=" {
      if (!replaced) {
        print k "=" v
        replaced = 1
      }
      next
    }
    { print }
    END {
      if (!replaced) {
        print k "=" v
      }
    }
  ' "$ENV_FILE" > "$tmp"
  chmod 600 "$tmp"
  mv "$tmp" "$ENV_FILE"
}

ensure_env_key() {
  local key="$1"
  local val="$2"
  if ! grep -qE "^[[:space:]]*${key}=" "$ENV_FILE"; then
    echo "${key}=${val}" >> "$ENV_FILE"
    echo "  [+] Generated ${key}"
  else
    local current
    current="$({ grep -E "^[[:space:]]*${key}=" "$ENV_FILE" || true; } | tail -n 1 | cut -d= -f2- | tr -d '\r' | sed -E 's/^[[:space:]]*["'\'']?//; s/["'\'']?[[:space:]]*$//')"
    if [[ -z "$current" ]]; then
      write_env_key_literal "$key" "$val"
      echo "  [+] Populated empty ${key}"
    fi
  fi
}

upsert_env_key() {
  local key="$1"
  local val="$2"
  write_env_key_literal "$key" "$val"
}

read_env_val() {
  local key="$1"
  local fallback="$2"
  local v
  v="$({ grep -E "^[[:space:]]*${key}=" "$ENV_FILE" || true; } | tail -n 1 | cut -d= -f2- | tr -d '\r' | sed -E 's/^[[:space:]]*["'\'']?//; s/["'\'']?[[:space:]]*$//')"
  echo "${v:-$fallback}"
}

check_legacy_core_volume() {
  local configured_vol
  configured_vol="$(read_env_val INFINIBAY_CORE_VOLUME "")"
  if [[ -n "$configured_vol" ]]; then
    info "Using configured INFINIBAY_CORE_VOLUME=${configured_vol}"
    return 0
  fi

  local legacy_vol=""
  legacy_vol="$("${DOCKER_CMD[@]}" volume ls --format '{{.Name}}' 2>/dev/null | grep -E '(^|_)infinization_data$' | head -n 1 || true)"
  if [[ -z "$legacy_vol" ]]; then
    return 0
  fi

  local target_vol="infinibay_core_data"
  local target_has_data=""
  if "${DOCKER_CMD[@]}" volume inspect "$target_vol" >/dev/null 2>&1; then
    target_has_data="$("${DOCKER_CMD[@]}" run --rm -v "${target_vol}:/d:ro" alpine sh -c 'ls -A /d 2>/dev/null | head -n1' 2>/dev/null || true)"
  fi

  if [[ -n "$target_has_data" ]]; then
    info "Canonical volume '${target_vol}' already contains data (legacy backup '${legacy_vol}' also present)."
    return 0
  fi

  echo ""
  warn "============================================================================"
  warn "LEGACY DOCKER VOLUME DETECTED: '${legacy_vol}'"
  warn "Infinibay Core now uses volume '${target_vol}' (mounted at /var/lib/infinibay)."
  warn "Starting with an empty '${target_vol}' volume would hide your existing VM disks!"
  warn "============================================================================"
  echo ""

  if confirm_prompt "Safely copy all data from '${legacy_vol}' into '${target_vol}' now (keeps '${legacy_vol}' untouched as backup)?" "Y"; then
    info "Creating '${target_vol}' and copying VM disks/data from '${legacy_vol}'..."
    "${DOCKER_CMD[@]}" volume create "$target_vol" >/dev/null
    if "${DOCKER_CMD[@]}" run --rm -v "${legacy_vol}:/from:ro" -v "${target_vol}:/to" alpine sh -c 'cp -a /from/. /to/'; then
      ok "Migration complete: '${target_vol}' populated from '${legacy_vol}'."
      info "Your original '${legacy_vol}' volume was NOT modified and remains as a backup."
      return 0
    else
      err "Automatic copy from '${legacy_vol}' to '${target_vol}' failed. Aborting to protect VM disks."
      exit 1
    fi
  else
    err "Aborted startup to avoid hiding existing VM disks in '${legacy_vol}'."
    echo "" >&2
    echo "To migrate manually (safe, non-destructive):" >&2
    echo "  docker volume create ${target_vol}" >&2
    echo "  docker run --rm -v ${legacy_vol}:/from:ro -v ${target_vol}:/to alpine sh -c 'cp -a /from/. /to/'" >&2
    echo "" >&2
    echo "Or pin the legacy volume in .env (advanced):" >&2
    echo "  echo 'INFINIBAY_CORE_VOLUME=${legacy_vol}' >> .env" >&2
    exit 1
  fi
}

detect_host_ip() {
  local iface="${1:-}"
  local ip=""
  if [[ -n "$iface" ]] && command -v ip >/dev/null 2>&1; then
    ip="$(ip -4 -o addr show dev "$iface" 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1 || true)"
  fi
  if [[ -z "$ip" ]] && command -v ip >/dev/null 2>&1; then
    ip="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if ($i=="src") {print $(i+1); exit}}' || true)"
  fi
  echo "${ip:-127.0.0.1}"
}

write_env_key_literal "INFINIBAY_VERSION" "$INFINIBAY_RELEASE_VERSION"
ensure_env_key "DB_NAME" "infinibay"
ensure_env_key "DB_USER" "infinibay"
ensure_env_key "DB_PASSWORD" "$(openssl rand -hex 16)"
ensure_env_key "TOKENKEY" "$(openssl rand -hex 32)"
ensure_env_key "IDENTITY_SECRET_KEY" "$(openssl rand -hex 32)"
if [[ -n "$(read_env_val INFINIBAY_AGENT_HMAC_SECRET "")" ]]; then
  : # Canonical INFINIBAY_AGENT_HMAC_SECRET already configured
elif [[ -n "$(read_env_val INFINISERVICE_HMAC_MASTER_SECRET "")" ]]; then
  warn "Legacy INFINISERVICE_HMAC_MASTER_SECRET detected in .env — preserving it so existing Infinibay Agent VMs stay paired."
  info "When convenient, rename INFINISERVICE_HMAC_MASTER_SECRET to INFINIBAY_AGENT_HMAC_SECRET (keeping the same value)."
else
  ensure_env_key "INFINIBAY_AGENT_HMAC_SECRET" "$(openssl rand -hex 32)"
fi
for legacy_core_var in INFINIZATION_DISK_DIR INFINIZATION_SOCKET_DIR INFINIZATION_PID_DIR INFINIZATION_DISABLE_SANDBOX; do
  if [[ -n "$(read_env_val "$legacy_core_var" "")" ]]; then
    warn "Legacy ${legacy_core_var} detected in .env — respected via fallback. Prefer INFINIBAY_CORE_* going forward."
  fi
done
HOST_LAN_IP="$(detect_host_ip "")"

is_port_in_use_by_other() {
  local port="$1"
  local container_name="$2"
  # If our own container already holds this port, it is not a conflict.
  if "${DOCKER_CMD[@]}" ps --filter "name=^/${container_name}$" --filter "status=running" --format '{{.Ports}}' 2>/dev/null | grep -q ":${port}->"; then
    return 1
  fi
  if command -v ss >/dev/null 2>&1; then
    ss -tlnH "sport = :${port}" 2>/dev/null | grep -q . && return 0 || return 1
  elif command -v lsof >/dev/null 2>&1; then
    lsof -iTCP:"${port}" -sTCP:LISTEN -Pn >/dev/null 2>&1 && return 0 || return 1
  fi
  return 1
}

resolve_free_port() {
  local env_key="$1"
  local default_port="$2"
  local container_name="$3"
  local label="$4"
  local current
  current="$(read_env_val "$env_key" "$default_port")"
  if ! is_port_in_use_by_other "$current" "$container_name"; then
    return 0
  fi
  warn "Port ${current} (${label}) is already in use by another process on this host."
  local candidate=$((current + 1))
  while (( candidate < current + 100 )) && is_port_in_use_by_other "$candidate" "$container_name"; do
    candidate=$((candidate + 1))
  done
  if [[ "$AUTO_YES" == "true" || ! -t 0 ]]; then
    upsert_env_key "$env_key" "$candidate"
    info "Auto-selected free port ${candidate} for ${env_key}."
  else
    local chosen=""
    read -r -p "  Enter an alternate port for ${label} [${candidate}]: " chosen
    chosen="${chosen:-$candidate}"
    upsert_env_key "$env_key" "$chosen"
    ok "Configured ${env_key}=${chosen}"
  fi
}

ensure_env_key "BACKEND_PORT" "4000"
ensure_env_key "FRONTEND_PORT" "3000"
ensure_env_key "PROXY_HTTP_PORT" "8080"
ensure_env_key "PROXY_HTTPS_PORT" "8443"
ensure_env_key "INFINIBAY_SITE_ADDRESS" ":8080"

ORIG_PROXY_HTTP_PORT="$(read_env_val PROXY_HTTP_PORT 8080)"
ORIG_FRONTEND_PORT="$(read_env_val FRONTEND_PORT 3000)"

if [[ "$HA_MODE" != "true" ]]; then
  resolve_free_port "PROXY_HTTP_PORT" "8080" "infinibay-proxy" "Caddy HTTP proxy"
  resolve_free_port "PROXY_HTTPS_PORT" "8443" "infinibay-proxy" "Caddy HTTPS proxy"
  resolve_free_port "FRONTEND_PORT" "3000" "infinibay-frontend" "Frontend Web UI"
  resolve_free_port "BACKEND_PORT" "4000" "infinibay-backend" "Backend GraphQL API"
fi

BACKEND_PORT_VAL="$(read_env_val BACKEND_PORT 4000)"
FRONTEND_PORT_VAL="$(read_env_val FRONTEND_PORT 3000)"
PROXY_HTTP_PORT_VAL="$(read_env_val PROXY_HTTP_PORT 8080)"

DEFAULT_ORIGINS="http://localhost:${FRONTEND_PORT_VAL},http://localhost:${PROXY_HTTP_PORT_VAL}"
if [[ -n "$HOST_LAN_IP" && "$HOST_LAN_IP" != "127.0.0.1" ]]; then
  DEFAULT_ORIGINS="${DEFAULT_ORIGINS},http://${HOST_LAN_IP}:${FRONTEND_PORT_VAL},http://${HOST_LAN_IP}:${PROXY_HTTP_PORT_VAL}"
fi

ensure_env_key "APP_HOST" "${HOST_LAN_IP:-localhost}"
ensure_env_key "GRAPHIC_HOST" "localhost"
ensure_env_key "ALLOWED_ORIGINS" "$DEFAULT_ORIGINS"
ensure_env_key "FRONTEND_URL" "http://localhost:${PROXY_HTTP_PORT_VAL}"
ensure_env_key "NEXT_PUBLIC_BACKEND_HOST" ""
ensure_env_key "NEXT_PUBLIC_GRAPHQL_API_URL" "/graphql"
ensure_env_key "INFINIBAY_AGENT_PORT" "9445"

# If resolve_free_port shifted PROXY_HTTP_PORT or FRONTEND_PORT, keep ALLOWED_ORIGINS
# and FRONTEND_URL synchronized with the resolved host ports.
if [[ "$HA_MODE" != "true" && ("$PROXY_HTTP_PORT_VAL" != "$ORIG_PROXY_HTTP_PORT" || "$FRONTEND_PORT_VAL" != "$ORIG_FRONTEND_PORT") ]]; then
  CUR_ORIGINS="$(read_env_val ALLOWED_ORIGINS "")"
  MERGED_ORIGINS="$CUR_ORIGINS"
  IFS=',' read -r -a _def_origins <<< "$DEFAULT_ORIGINS"
  for _orig in "${_def_origins[@]}"; do
    [[ -z "$_orig" ]] && continue
    if [[ ",${MERGED_ORIGINS}," != *",${_orig},"* ]]; then
      MERGED_ORIGINS="${MERGED_ORIGINS:+${MERGED_ORIGINS},}${_orig}"
    fi
  done
  if [[ "$MERGED_ORIGINS" != "$CUR_ORIGINS" ]]; then
    upsert_env_key "ALLOWED_ORIGINS" "$MERGED_ORIGINS"
    info "Updated ALLOWED_ORIGINS for resolved host ports (${FRONTEND_PORT_VAL}/${PROXY_HTTP_PORT_VAL})."
  fi
  if [[ "$PROXY_HTTP_PORT_VAL" != "$ORIG_PROXY_HTTP_PORT" ]]; then
    CUR_FRONTEND_URL="$(read_env_val FRONTEND_URL "")"
    if [[ -z "$CUR_FRONTEND_URL" \
       || "$CUR_FRONTEND_URL" == "http://localhost:${ORIG_PROXY_HTTP_PORT}" \
       || "$CUR_FRONTEND_URL" == "http://127.0.0.1:${ORIG_PROXY_HTTP_PORT}" \
       || "$CUR_FRONTEND_URL" == "http://${HOST_LAN_IP}:${ORIG_PROXY_HTTP_PORT}" ]]; then
      UPDATED_FRONTEND_URL="${CUR_FRONTEND_URL%:${ORIG_PROXY_HTTP_PORT}}:${PROXY_HTTP_PORT_VAL}"
      [[ -z "$CUR_FRONTEND_URL" ]] && UPDATED_FRONTEND_URL="http://localhost:${PROXY_HTTP_PORT_VAL}"
      upsert_env_key "FRONTEND_URL" "$UPDATED_FRONTEND_URL"
      info "Updated FRONTEND_URL to ${UPDATED_FRONTEND_URL}."
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Runtime Bind-Mount Directories, Source Build & Prebuilt Artifact Bundle
# (Runs for BOTH single-node and HA deployments before branching)
# ---------------------------------------------------------------------------
mkdir -p \
  "${ROOT_DIR}/agent/prebuilt" \
  "${ROOT_DIR}/hyperion/build" \
  "${ROOT_DIR}/helios/target/windows-guest-bundle" \
  "${ROOT_DIR}/infinigpu/prebuilt"

PREBUILT_STAMP_FILE="${ROOT_DIR}/.prebuilt-version"
REL_VER=""
if [[ -f "${ROOT_DIR}/VERSION" ]]; then
  REL_VER="$(tr -d '[:space:]' < "${ROOT_DIR}/VERSION")"
fi

# Optional full from-source compilation (Demantoid -> Hyperion -> Agent -> Helios guest -> infinigpu-diag)
if [[ "$DO_BUILD_FROM_SOURCE" == "true" ]]; then
  if [[ -x "${ROOT_DIR}/scripts/build-from-source.sh" ]]; then
    info "Building native runtime components from source (Demantoid, Hyperion, Agent, Helios guest, infinigpu-diag)..."
    "${ROOT_DIR}/scripts/build-from-source.sh" --all
    printf '%s\n' "${REL_VER:-$INFINIBAY_RELEASE_VERSION}" > "$PREBUILT_STAMP_FILE"
  else
    err "scripts/build-from-source.sh not found."
    exit 1
  fi
fi

# Auto-fetch prebuilt runtime bundle (Infinibay Agent binaries/scripts, Hyperion VMM,
# Helios Linux/Windows guest GPU ICDs, infinigpu-diag) for git-clone installs or version upgrades.
INSTALLED_PREBUILT_VER=""
if [[ -f "$PREBUILT_STAMP_FILE" ]]; then
  INSTALLED_PREBUILT_VER="$(tr -d '[:space:]' < "$PREBUILT_STAMP_FILE")"
fi

NEED_PREBUILT="false"
if [[ "$HA_ROLE" != "witness" ]]; then
  if [[ ! -x "${ROOT_DIR}/agent/prebuilt/binaries/linux/infinibay-agent" \
     || ! -f "${ROOT_DIR}/agent/prebuilt/install/install-linux.sh" \
     || ! -x "${ROOT_DIR}/hyperion/build/hyperion" ]]; then
    NEED_PREBUILT="true"
  fi
  if [[ "$USE_GPU" == "true" ]] && [[ ! -f "${ROOT_DIR}/helios/target/windows-guest-bundle/linux/helios-guest-linux.tar.gz" || ! -x "${ROOT_DIR}/infinigpu/prebuilt/infinigpu-diag" ]]; then
    NEED_PREBUILT="true"
  fi
  if [[ "$IS_UPGRADE" == "true" && "$DO_BUILD_FROM_SOURCE" != "true" ]]; then
    NEED_PREBUILT="true"
  elif [[ -n "$REL_VER" && "$INSTALLED_PREBUILT_VER" != "$REL_VER" ]]; then
    NEED_PREBUILT="true"
  fi
fi

if [[ "$NEED_PREBUILT" == "true" && -n "$REL_VER" ]]; then
  PREBUILT_ARCH="$(uname -m)"
  PREBUILT_URL="https://github.com/Infinibay/Infinibay/releases/download/v${REL_VER}/infinibay-v${REL_VER}-prebuilt-linux-${PREBUILT_ARCH}.tar.gz"
  info "Fetching prebuilt runtime artifacts (Agent, Hyperion VMM, Helios guest drivers, infinigpu-diag) for v${REL_VER}..."
  PREBUILT_TMP="${ROOT_DIR}/.infinibay-prebuilt.tar.gz.tmp"
  if curl -fsSL --connect-timeout 15 --retry 2 -o "$PREBUILT_TMP" "$PREBUILT_URL"; then
    tar -xzf "$PREBUILT_TMP" -C "${ROOT_DIR}"
    rm -f "$PREBUILT_TMP"
    [[ -f "${ROOT_DIR}/hyperion/build/hyperion" ]] && chmod +x "${ROOT_DIR}/hyperion/build/hyperion"
    [[ -f "${ROOT_DIR}/infinigpu/prebuilt/infinigpu-diag" ]] && chmod +x "${ROOT_DIR}/infinigpu/prebuilt/infinigpu-diag"
    printf '%s\n' "$REL_VER" > "$PREBUILT_STAMP_FILE"
    ok "Prebuilt runtime artifacts installed for v${REL_VER}"
  else
    rm -f "$PREBUILT_TMP"
    warn "Could not download prebuilt bundle from ${PREBUILT_URL}."
    MISSING_NATIVE_ARTIFACTS=false
    if [[ ! -x "${ROOT_DIR}/agent/prebuilt/binaries/linux/infinibay-agent" \
       || ! -f "${ROOT_DIR}/agent/prebuilt/install/install-linux.sh" \
       || ! -x "${ROOT_DIR}/hyperion/build/hyperion" ]]; then
      MISSING_NATIVE_ARTIFACTS=true
    fi
    if [[ "$USE_GPU" == "true" ]] && [[ ! -f "${ROOT_DIR}/helios/target/windows-guest-bundle/linux/helios-guest-linux.tar.gz" || ! -x "${ROOT_DIR}/infinigpu/prebuilt/infinigpu-diag" ]]; then
      MISSING_NATIVE_ARTIFACTS=true
    fi
    if [[ "$MISSING_NATIVE_ARTIFACTS" == "true" && "$DO_BUILD_FROM_SOURCE" != "true" && -x "${ROOT_DIR}/scripts/build-from-source.sh" ]]; then
      if confirm_prompt "Native runtime artifacts are missing and prebuilt download failed. Build from source now?" "Y"; then
        info "Falling back to from-source build (Demantoid, Hyperion, Agent, Helios guest, infinigpu-diag)..."
        "${ROOT_DIR}/scripts/build-from-source.sh" --all
        printf '%s\n' "${REL_VER:-$INFINIBAY_RELEASE_VERSION}" > "$PREBUILT_STAMP_FILE"
        ok "Built native runtime artifacts from source for v${REL_VER:-$INFINIBAY_RELEASE_VERSION}"
      else
        warn "Continuing with local files (some runtime binaries may be missing)."
      fi
    else
      warn "Continuing with local files."
    fi
  fi
fi

if [[ -x "${ROOT_DIR}/hyperion/build/hyperion" ]]; then
  upsert_env_key "INFINIBAY_HYPERVISOR" "hyperion"
else
  ensure_env_key "INFINIBAY_HYPERVISOR" "qemu"
fi

# Generate a small host-device overlay for non-GPU deployments so VMs still get
# /dev/vhost-vsock (HyperBus guest agent) and /dev/vhost-net when present on host,
# without hard-failing on hosts that lack those device nodes.
generate_host_device_overlay() {
  local svc="$1"
  local out_file="$2"
  local devs=()
  local dev
  for dev in /dev/vhost-net /dev/vhost-vsock; do
    if [[ -c "$dev" ]]; then
      devs+=("$dev")
    fi
  done
  if [[ ${#devs[@]} -eq 0 ]]; then
    rm -f "$out_file"
    return 1
  fi
  local tmp="${out_file}.tmp.$$"
  {
    echo "# Auto-generated by infinibay-init.sh — optional host vhost devices for non-GPU mode."
    echo "services:"
    echo "  ${svc}:"
    echo "    devices:"
    for dev in "${devs[@]}"; do
      echo "      - ${dev}:${dev}"
    done
  } > "$tmp"
  mv "$tmp" "$out_file"
  return 0
}

# Seed RBAC roles, Default department, /setup wizard (and optional explicit Super Admin).
# Passes all -e variables inline so `sudo docker` env_reset never strips them.
seed_initial_database() {
  local compose_args=("$@")
  local existing_users="-1"
  local attempt
  for attempt in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    existing_users="$("${DOCKER_CMD[@]}" compose "${compose_args[@]}" exec -T backend node -e '
      const { PrismaClient } = require("@prisma/client");
      const p = new PrismaClient();
      p.user.count().then((c) => { console.log(c); return p.$disconnect(); }).catch(() => { console.log(-1); process.exit(0); });
    ' 2>/dev/null | tr -d '\r\n' | grep -Eo '^-?[0-9]+$' | tail -n1 || echo "-1")"
    if [[ "$existing_users" =~ ^[0-9]+$ ]]; then
      break
    fi
    sleep 2
  done

  if [[ "$existing_users" == "0" ]]; then
    if [[ "$ADMIN_EXPLICIT" == "true" ]]; then
      local allow_weak_val="0"
      [[ "$ADMIN_ALLOW_WEAK" == "true" ]] && allow_weak_val="1"
      info "Empty database detected — seeding Super Admin (${ADMIN_EMAIL}), RBAC roles, Default department, and /setup..."
      if "${DOCKER_CMD[@]}" compose "${compose_args[@]}" exec -T \
           -e "DEFAULT_ADMIN_EMAIL=${ADMIN_EMAIL}" \
           -e "DEFAULT_ADMIN_PASSWORD=${ADMIN_PASSWORD}" \
           -e "DEFAULT_ADMIN_FIRST_NAME=${ADMIN_FIRST_NAME}" \
           -e "DEFAULT_ADMIN_LAST_NAME=${ADMIN_LAST_NAME}" \
           -e "ALLOW_WEAK_ADMIN_PASSWORD=${allow_weak_val}" \
           backend npm run seed; then
        SEED_RAN=true
        ok "Initial Super Admin (${ADMIN_EMAIL}), roles, Default department, and /setup wizard initialized"
      else
        warn "Database seed returned a non-zero exit code. You can retry with: docker compose exec backend npm run seed"
      fi
    else
      info "Empty database detected — seeding RBAC roles, Default department, and opening /setup wizard..."
      if "${DOCKER_CMD[@]}" compose "${compose_args[@]}" exec -T \
           -e "SKIP_ADMIN_SEED=1" \
           backend npm run seed; then
        SEED_RAN=true
        ok "Roles, Default department, and /setup wizard initialized (create your Super Admin in the browser at /setup)"
      else
        warn "Database seed returned a non-zero exit code. You can retry with: docker compose exec -e SKIP_ADMIN_SEED=1 backend npm run seed"
      fi
    fi
  elif [[ "$existing_users" =~ ^[1-9][0-9]*$ ]]; then
    ok "Database already initialized (${existing_users} user(s) present); preserving existing accounts"
  else
    warn "Could not verify user count inside backend; skipping automatic seed."
  fi
}

# ---------------------------------------------------------------------------
# HA Deployment Branch (when --ha is passed; 1-node mode skips this entirely)
# ---------------------------------------------------------------------------
if [[ "$HA_MODE" == "true" ]]; then
  HA_NODE_NAME="${HA_NODE_NAME:-$(hostname)}"
  HA_NODE_IP="${HA_NODE_IP:-$(detect_host_ip "$HA_INTERFACE")}"

  if [[ -n "$HA_SHARED_STORAGE" ]]; then
    if [[ ! -d "$HA_SHARED_STORAGE" ]]; then
      err "Shared storage path '${HA_SHARED_STORAGE}' does not exist or is not mounted."
      err "Mount your NFSv4.2 share (e.g. mount -t nfs4 -o hard,nfsvers=4.2,timeo=60,retrans=3 <nas>:/export ${HA_SHARED_STORAGE}) and re-run."
      exit 1
    fi
    if command -v mountpoint >/dev/null 2>&1 && ! mountpoint -q "$HA_SHARED_STORAGE"; then
      warn "'${HA_SHARED_STORAGE}' exists locally but is not an active mountpoint. For real multi-node HA, mount an NFSv4.2 share here."
    else
      fs_type="$(df -T "$HA_SHARED_STORAGE" 2>/dev/null | tail -n1 | awk '{print $2}' || true)"
      if [[ "$fs_type" == "nfs" ]]; then
        warn "'${HA_SHARED_STORAGE}' appears to be mounted as NFSv3 (fs=${fs_type}). Use NFSv4.2 (nfsvers=4.2) for reliable QCOW2 file locking."
      fi
    fi
    if [[ "$HA_ACTION" == "init" ]]; then
      mkdir -p \
        "${HA_SHARED_STORAGE}/ca" \
        "${HA_SHARED_STORAGE}/iso/temp" \
        "${HA_SHARED_STORAGE}/iso/permanent" \
        "${HA_SHARED_STORAGE}/wallpapers" \
        "${HA_SHARED_STORAGE}/disks" \
        "${HA_SHARED_STORAGE}/caddy" \
        "${HA_SHARED_STORAGE}/backups"
      chmod 700 "${HA_SHARED_STORAGE}/ca"
      ok "Prepared shared storage directories under ${HA_SHARED_STORAGE}"
    fi
  fi

  PRIMARY_NODE_IP=""
  PRIMARY_NODE_NAME=""

  if [[ "$HA_ACTION" == "init" ]]; then
    # Generate strong HA-specific secrets on the initial Control Plane node
    ensure_env_key "PATRONI_SUPERUSER_PASSWORD" "$(openssl rand -hex 20)"
    ensure_env_key "PATRONI_REPLICATION_PASSWORD" "$(openssl rand -hex 20)"
    ensure_env_key "PATRONI_RESTAPI_USER" "patroni"
    ensure_env_key "PATRONI_RESTAPI_PASSWORD" "$(openssl rand -hex 20)"
    ensure_env_key "ETCD_CLUSTER_TOKEN" "infinibay-etcd-$(openssl rand -hex 8)"
    ensure_env_key "KEEPALIVED_AUTH_PASS" "$(openssl rand -hex 8)"
    ensure_env_key "INFINIBAY_CLUSTER_TOKEN" "$(openssl rand -hex 24)"
    HA_TOKEN="$({ grep -E '^[[:space:]]*INFINIBAY_CLUSTER_TOKEN=' "$ENV_FILE" || true; } | tail -n 1 | cut -d= -f2- | tr -d '\r')"

    # Write encrypted cluster bootstrap bundle so joining control-plane/witness nodes
    # receive identical shared secrets (DB, Patroni, etcd, Keepalived, JWT/HMAC).
    BUNDLE_PATH="${HA_SHARED_STORAGE}/ca/cluster-bootstrap.enc"
    BUNDLE_PLAIN="$(mktemp)"
    chmod 600 "$BUNDLE_PLAIN"
    {
      for k in DB_NAME DB_USER DB_PASSWORD TOKENKEY IDENTITY_SECRET_KEY INFINIBAY_AGENT_HMAC_SECRET INFINISERVICE_HMAC_MASTER_SECRET \
               PATRONI_SUPERUSER_PASSWORD PATRONI_REPLICATION_PASSWORD PATRONI_RESTAPI_USER PATRONI_RESTAPI_PASSWORD \
               ETCD_CLUSTER_TOKEN KEEPALIVED_AUTH_PASS; do
        v="$({ grep -E "^[[:space:]]*${k}=" "$ENV_FILE" || true; } | tail -n 1 | cut -d= -f2- | tr -d '\r')"
        [[ -n "$v" ]] && printf '%s=%s\n' "$k" "$v"
      done
      printf 'PRIMARY_NODE_NAME=%s\n' "$HA_NODE_NAME"
      printf 'PRIMARY_NODE_IP=%s\n' "$HA_NODE_IP"
      printf 'INFINIBAY_VIP=%s\n' "$HA_VIP"
    } > "$BUNDLE_PLAIN"
    HA_BUNDLE_PASS="$HA_TOKEN" openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -salt \
      -in "$BUNDLE_PLAIN" -out "${BUNDLE_PATH}.tmp" -pass env:HA_BUNDLE_PASS
    chmod 600 "${BUNDLE_PATH}.tmp"
    mv "${BUNDLE_PATH}.tmp" "$BUNDLE_PATH"
    rm -f "$BUNDLE_PLAIN"
    ok "Encrypted cluster bootstrap bundle saved to ${BUNDLE_PATH}"
  else
    upsert_env_key "INFINIBAY_CLUSTER_TOKEN" "$HA_TOKEN"

    # Control-plane and witness joins MUST import shared cluster secrets from the
    # encrypted bootstrap bundle so Keepalived, etcd, Patroni, and JWTs match across nodes.
    if [[ "$HA_ROLE" == "control-plane" || "$HA_ROLE" == "witness" ]]; then
      BUNDLE_PATH="${HA_BUNDLE_FILE:-}"
      if [[ -z "$BUNDLE_PATH" && -n "$HA_SHARED_STORAGE" ]]; then
        BUNDLE_PATH="${HA_SHARED_STORAGE}/ca/cluster-bootstrap.enc"
      fi
      if [[ -z "$BUNDLE_PATH" || ! -r "$BUNDLE_PATH" ]]; then
        err "Cannot locate cluster bootstrap bundle (${BUNDLE_PATH:-unset})."
        err "Copy <shared-storage>/ca/cluster-bootstrap.enc from the primary node and pass --bundle <path> (or mount --shared-storage)."
        exit 1
      fi
      BUNDLE_PLAIN="$(mktemp)"
      chmod 600 "$BUNDLE_PLAIN"
      if ! HA_BUNDLE_PASS="$HA_TOKEN" openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 \
        -in "$BUNDLE_PATH" -out "$BUNDLE_PLAIN" -pass env:HA_BUNDLE_PASS 2>/dev/null; then
        rm -f "$BUNDLE_PLAIN"
        err "Failed to decrypt ${BUNDLE_PATH}. Verify --token matches the cluster join token."
        exit 1
      fi
      while IFS='=' read -r bk bv; do
        [[ -z "$bk" ]] && continue
        case "$bk" in
          PRIMARY_NODE_IP) PRIMARY_NODE_IP="$bv" ;;
          PRIMARY_NODE_NAME) PRIMARY_NODE_NAME="$bv" ;;
          DB_NAME|DB_USER|DB_PASSWORD|TOKENKEY|IDENTITY_SECRET_KEY|INFINIBAY_AGENT_HMAC_SECRET|INFINISERVICE_HMAC_MASTER_SECRET|\
          PATRONI_SUPERUSER_PASSWORD|PATRONI_REPLICATION_PASSWORD|PATRONI_RESTAPI_USER|PATRONI_RESTAPI_PASSWORD|\
          ETCD_CLUSTER_TOKEN|KEEPALIVED_AUTH_PASS)
            upsert_env_key "$bk" "$bv"
            ;;
        esac
      done < "$BUNDLE_PLAIN"
      rm -f "$BUNDLE_PLAIN"
      ok "Synced shared cluster secrets from encrypted bootstrap bundle"

      # Register this node with existing etcd cluster if --etcd-peers wasn't manually provided
      if [[ -z "$HA_ETCD_PEERS" ]]; then
        ETCD_SEED_EP="http://${PRIMARY_NODE_IP:-${HA_VIP}}:2379"
        info "Registering etcd member '${HA_NODE_NAME}' (http://${HA_NODE_IP}:2380) against ${ETCD_SEED_EP}..."
        ADD_OUT=""
        ADD_OUT="$("${DOCKER_CMD[@]}" run --rm --network host quay.io/coreos/etcd:v3.5.17 \
          etcdctl --endpoints="${ETCD_SEED_EP}" member add "${HA_NODE_NAME}" --peer-urls="http://${HA_NODE_IP}:2380" 2>&1)" || {
            warn "etcdctl member add returned non-zero (member may already exist): ${ADD_OUT}"
            ADD_OUT=""
          }
        PARSED_CLUSTER="$(printf '%s\n' "$ADD_OUT" | grep -E '^ETCD_INITIAL_CLUSTER=' | tail -n1 | cut -d= -f2- | tr -d '"' || true)"
        if [[ -n "$PARSED_CLUSTER" ]]; then
          HA_ETCD_PEERS="$PARSED_CLUSTER"
          ok "Registered etcd member: ${HA_ETCD_PEERS}"
        elif [[ -n "$PRIMARY_NODE_NAME" && -n "$PRIMARY_NODE_IP" ]]; then
          HA_ETCD_PEERS="${PRIMARY_NODE_NAME}=http://${PRIMARY_NODE_IP}:2380,${HA_NODE_NAME}=http://${HA_NODE_IP}:2380"
        fi
      fi
    fi
  fi

  upsert_env_key "INFINIBAY_CLUSTER_MODE" "ha"
  upsert_env_key "INFINIBAY_NODE_ROLE" "$HA_ROLE"
  upsert_env_key "INFINIBAY_NODE_NAME" "$HA_NODE_NAME"
  upsert_env_key "NODE_IP" "$HA_NODE_IP"
  upsert_env_key "NODE_ADDRESS" "$HA_NODE_IP"
  upsert_env_key "INFINIBAY_VIP" "$HA_VIP"
  upsert_env_key "INFINIBAY_CONTROL_PLANE_CN" "infinibay-control-plane"
  upsert_env_key "INFINIBAY_CLUSTER_MTLS" "1"
  upsert_env_key "INFINIBAY_CLUSTER_PORT" "4433"
  upsert_env_key "INFINIBAY_AGENT_PORT" "9445"
  upsert_env_key "HEARTBEAT_INTERVAL_MS" "10000"
  upsert_env_key "INFINIBAY_SELF_FENCE_MS" "30000"
  [[ -n "$HA_SHARED_STORAGE" ]] && upsert_env_key "INFINIBAY_SHARED_STORAGE" "$HA_SHARED_STORAGE"
  [[ -n "$HA_INTERFACE" ]] && upsert_env_key "KEEPALIVED_INTERFACE" "$HA_INTERFACE"
  [[ -n "$HA_UNICAST_PEERS" ]] && upsert_env_key "KEEPALIVED_UNICAST_PEERS" "$HA_UNICAST_PEERS"

  HA_COMPOSE_FILES=()
  HA_PROFILES=()

  case "$HA_ROLE" in
    control-plane)
      if [[ "$HA_ACTION" == "init" ]]; then
        upsert_env_key "KEEPALIVED_PRIORITY" "110"
        upsert_env_key "ETCD_INITIAL_CLUSTER_STATE" "new"
        upsert_env_key "ETCD_INITIAL_CLUSTER" "${HA_ETCD_PEERS:-${HA_NODE_NAME}=http://${HA_NODE_IP}:2380}"
        upsert_env_key "PATRONI_NODES" "${HA_PATRONI_NODES:-${HA_NODE_IP}}"
        upsert_env_key "INFINIBAY_ETCD_ENDPOINTS" "http://${HA_NODE_IP}:2379"
        upsert_env_key "INFINIBAY_PATRONI_URLS" "http://${HA_NODE_IP}:8008"
      else
        upsert_env_key "KEEPALIVED_PRIORITY" "100"
        upsert_env_key "ETCD_INITIAL_CLUSTER_STATE" "existing"
        upsert_env_key "ETCD_INITIAL_CLUSTER" "${HA_ETCD_PEERS:-${HA_NODE_NAME}=http://${HA_NODE_IP}:2380}"
        upsert_env_key "PATRONI_NODES" "${HA_PATRONI_NODES:-${PRIMARY_NODE_IP:-${HA_VIP}},${HA_NODE_IP}}"
        upsert_env_key "INFINIBAY_ETCD_ENDPOINTS" "http://${PRIMARY_NODE_IP:-${HA_VIP}}:2379,http://${HA_NODE_IP}:2379"
        upsert_env_key "INFINIBAY_PATRONI_URLS" "http://${PRIMARY_NODE_IP:-${HA_VIP}}:8008,http://${HA_NODE_IP}:8008"
        if [[ -z "$HA_UNICAST_PEERS" && -n "$PRIMARY_NODE_IP" ]]; then
          upsert_env_key "KEEPALIVED_UNICAST_PEERS" "$PRIMARY_NODE_IP"
        fi
      fi
      upsert_env_key "ETCD_NAME" "$HA_NODE_NAME"
      upsert_env_key "ALLOWED_ORIGINS" "http://${HA_VIP}:8080,https://${HA_VIP}:8443,http://localhost:8080"
      upsert_env_key "FRONTEND_URL" "http://${HA_VIP}:8080"

      HA_COMPOSE_FILES=(-f "${ROOT_DIR}/docker-compose.yml" -f "${ROOT_DIR}/docker-compose.ha.yml")
      COMPOSE_FILE_STR="docker-compose.yml:docker-compose.ha.yml"
      HA_PROFILES=(--profile compute)
      if [[ "$USE_GPU" == "true" ]]; then
        HA_COMPOSE_FILES+=(-f "${ROOT_DIR}/ha/docker-compose.compute-gpu.yml")
        COMPOSE_FILE_STR="${COMPOSE_FILE_STR}:ha/docker-compose.compute-gpu.yml"
        if [[ -x "${ROOT_DIR}/scripts/generate-gpu-overlay.sh" ]]; then
          info "Generating host-specific multi-vendor GPU overlay for HA compute-agent (docker-compose.gpu.local.yml)..."
          "${ROOT_DIR}/scripts/generate-gpu-overlay.sh" --service compute-agent --out "${ROOT_DIR}/docker-compose.gpu.local.yml"
          HA_COMPOSE_FILES+=(-f "${ROOT_DIR}/docker-compose.gpu.local.yml")
          COMPOSE_FILE_STR="${COMPOSE_FILE_STR}:docker-compose.gpu.local.yml"
          if [[ -c /dev/nvidiactl ]]; then
            ok "Generated NVIDIA GPU overlay for compute-agent and staged host NVIDIA libraries"
          else
            ok "Generated Mesa/DRM (AMD/Intel) GPU overlay for compute-agent"
          fi
        else
          warn "scripts/generate-gpu-overlay.sh not found; GPU overlay will use defaults."
        fi
        upsert_env_key "INFINIGPU_ENABLED" "true"
        ensure_env_key "INFINIGPU_HELIOS_ENABLED" "true"
      else
        upsert_env_key "INFINIGPU_ENABLED" "false"
        upsert_env_key "INFINIGPU_HELIOS_ENABLED" "false"
        if generate_host_device_overlay "compute-agent" "${ROOT_DIR}/docker-compose.host.local.yml"; then
          HA_COMPOSE_FILES+=(-f "${ROOT_DIR}/docker-compose.host.local.yml")
          COMPOSE_FILE_STR="${COMPOSE_FILE_STR}:docker-compose.host.local.yml"
        fi
      fi
      if [[ "$HA_WATCHDOG" == "true" ]]; then
        if [[ -e /dev/watchdog ]]; then
          HA_COMPOSE_FILES+=(-f "${ROOT_DIR}/ha/docker-compose.compute-watchdog.yml")
          COMPOSE_FILE_STR="${COMPOSE_FILE_STR}:ha/docker-compose.compute-watchdog.yml"
          upsert_env_key "INFINIBAY_WATCHDOG_DEVICE" "/dev/watchdog"
          ok "Linux watchdog (/dev/watchdog) enabled for hyperconverged compute-agent fencing"
        else
          warn "--watchdog requested, but /dev/watchdog not found (load 'softdog' or hardware watchdog kernel module)."
        fi
      fi
      upsert_env_key "COMPOSE_FILE" "$COMPOSE_FILE_STR"
      upsert_env_key "COMPOSE_PROFILES" "compute"
      ;;

    witness)
      upsert_env_key "ETCD_NAME" "$HA_NODE_NAME"
      upsert_env_key "ETCD_INITIAL_CLUSTER_STATE" "existing"
      upsert_env_key "ETCD_INITIAL_CLUSTER" "${HA_ETCD_PEERS:-${HA_NODE_NAME}=http://${HA_NODE_IP}:2380}"
      HA_COMPOSE_FILES=(-f "${ROOT_DIR}/ha/docker-compose.witness.yml")
      upsert_env_key "COMPOSE_FILE" "ha/docker-compose.witness.yml"
      ;;

    compute)
      HA_COMPOSE_FILES=(-f "${ROOT_DIR}/docker-compose.compute.yml")
      COMPOSE_FILE_STR="docker-compose.compute.yml"
      if [[ "$USE_GPU" == "true" ]]; then
        HA_COMPOSE_FILES+=(-f "${ROOT_DIR}/docker-compose.gpu.yml")
        COMPOSE_FILE_STR="${COMPOSE_FILE_STR}:docker-compose.gpu.yml"
        if [[ -x "${ROOT_DIR}/scripts/generate-gpu-overlay.sh" ]]; then
          info "Generating host-specific multi-vendor GPU overlay for compute node (docker-compose.gpu.local.yml)..."
          "${ROOT_DIR}/scripts/generate-gpu-overlay.sh" --service backend --out "${ROOT_DIR}/docker-compose.gpu.local.yml"
          HA_COMPOSE_FILES+=(-f "${ROOT_DIR}/docker-compose.gpu.local.yml")
          COMPOSE_FILE_STR="${COMPOSE_FILE_STR}:docker-compose.gpu.local.yml"
          if [[ -c /dev/nvidiactl ]]; then
            ok "Generated NVIDIA GPU overlay for compute node and staged host NVIDIA libraries"
          else
            ok "Generated Mesa/DRM (AMD/Intel) GPU overlay for compute node"
          fi
        else
          warn "scripts/generate-gpu-overlay.sh not found; GPU overlay will use defaults."
        fi
        upsert_env_key "INFINIGPU_ENABLED" "true"
        ensure_env_key "INFINIGPU_HELIOS_ENABLED" "true"
      else
        upsert_env_key "INFINIGPU_ENABLED" "false"
        upsert_env_key "INFINIGPU_HELIOS_ENABLED" "false"
        if generate_host_device_overlay "backend" "${ROOT_DIR}/docker-compose.host.local.yml"; then
          HA_COMPOSE_FILES+=(-f "${ROOT_DIR}/docker-compose.host.local.yml")
          COMPOSE_FILE_STR="${COMPOSE_FILE_STR}:docker-compose.host.local.yml"
        fi
      fi
      if [[ "$HA_WATCHDOG" == "true" ]]; then
        if [[ -e /dev/watchdog ]]; then
          HA_COMPOSE_FILES+=(-f "${ROOT_DIR}/ha/docker-compose.watchdog.yml")
          COMPOSE_FILE_STR="${COMPOSE_FILE_STR}:ha/docker-compose.watchdog.yml"
          upsert_env_key "INFINIBAY_WATCHDOG_DEVICE" "/dev/watchdog"
          ok "Linux watchdog (/dev/watchdog) enabled for compute fencing"
        else
          warn "--watchdog requested, but /dev/watchdog not found (load 'softdog' or hardware watchdog kernel module)."
        fi
      fi
      upsert_env_key "COMPOSE_FILE" "$COMPOSE_FILE_STR"
      ;;
  esac

  if [[ "$HA_ROLE" == "control-plane" || "$HA_ROLE" == "compute" ]]; then
    check_legacy_core_volume
  fi

  echo "==> 3/5 Validating HA Docker Compose configuration (role=${HA_ROLE})..."
  "${DOCKER_CMD[@]}" compose "${HA_PROFILES[@]}" "${HA_COMPOSE_FILES[@]}" config --quiet
  ok "HA Docker Compose configuration is valid"

  echo "==> 4/5 Starting Infinibay HA services (role=${HA_ROLE})..."
  if [[ "$USE_GPU" == "true" && "$DO_BUILD" == "true" && -x "${ROOT_DIR}/scripts/build-dm-toolchain.sh" ]]; then
    info "Ensuring shared Demantoid compiler toolchain image (infinibay-dm-toolchain:local)..."
    DM_TC_FLAG="--if-missing"
    [[ "$DO_BUILD_FROM_SOURCE" == "true" ]] && DM_TC_FLAG="--force"
    "${ROOT_DIR}/scripts/build-dm-toolchain.sh" "$DM_TC_FLAG"
  fi
  UP_ARGS=(up -d --remove-orphans)
  if [[ "$DO_BUILD" == "true" ]]; then
    UP_ARGS+=(--build)
  fi
  PREV_BACKEND_ID="$("${DOCKER_CMD[@]}" inspect -f '{{.Id}}' infinibay-backend 2>/dev/null || true)"
  "${DOCKER_CMD[@]}" compose "${HA_PROFILES[@]}" "${HA_COMPOSE_FILES[@]}" "${UP_ARGS[@]}"
  NEW_BACKEND_ID="$("${DOCKER_CMD[@]}" inspect -f '{{.Id}}' infinibay-backend 2>/dev/null || true)"
  if [[ "$USE_GPU" == "true" && -n "$PREV_BACKEND_ID" && -n "$NEW_BACKEND_ID" && "$PREV_BACKEND_ID" != "$NEW_BACKEND_ID" ]]; then
    info "Backend container recreated; recreating GPU sidecars to sync shared network/PID namespace..."
    "${DOCKER_CMD[@]}" compose "${HA_PROFILES[@]}" "${HA_COMPOSE_FILES[@]}" up -d --no-deps --force-recreate infinigpu-host helios-host || true
  fi

  if [[ "$HA_ACTION" == "init" ]]; then
    echo "==> 5/5 Checking initial HA database bootstrap..."
    seed_initial_database "${HA_PROFILES[@]}" "${HA_COMPOSE_FILES[@]}"
  fi

  echo ""
  echo -e "${C_GREEN}${C_BOLD}Infinibay HA node ready (action=${HA_ACTION}, role=${HA_ROLE}, node=${HA_NODE_NAME}):${C_RESET}"
  echo "  Control Plane VIP: ${HA_VIP}"
  echo "  Node LAN IP:       ${HA_NODE_IP}"
  echo "  Check cluster:     ./infinibay-cluster.sh status"
  if [[ "$HA_ACTION" == "init" ]]; then
    if [[ "$SEED_RAN" == "true" && "$ADMIN_EXPLICIT" == "true" ]]; then
      echo ""
      echo -e "  ${C_BOLD}Initial Super Admin credentials:${C_RESET}"
      echo "    Email:    ${ADMIN_EMAIL}"
      if [[ "$ADMIN_PASSWORD_GENERATED" == "true" ]]; then
        echo "    Password: ${ADMIN_PASSWORD}  (auto-generated — save this!)"
      else
        echo "    Password: (the password you passed via --admin-password)"
      fi
    fi
    echo ""
    echo -e "${C_BOLD}Join additional nodes to this HA cluster:${C_RESET}"
    echo "  # Control Plane standby + Compute:"
    echo "  ./infinibay-init.sh --ha --join ${HA_VIP} --role control-plane --interface ${HA_INTERFACE} --shared-storage ${HA_SHARED_STORAGE} --token ${HA_TOKEN}"
    echo ""
    echo "  # Quorum Witness (512 MB RAM / 1 vCPU etcd-only — copy ${HA_SHARED_STORAGE}/ca/cluster-bootstrap.enc):"
    echo "  ./infinibay-init.sh --ha --join ${HA_VIP} --role witness --bundle ./cluster-bootstrap.enc --token ${HA_TOKEN}"
    echo ""
    echo "  # Dedicated Compute node (add --gpu if GPU present):"
    echo "  ./infinibay-init.sh --ha --join ${HA_VIP} --role compute --shared-storage ${HA_SHARED_STORAGE} --token ${HA_TOKEN}"
    echo ""
    info "Tip: pass --token-file <path> or INFINIBAY_JOIN_TOKEN=<tok> to avoid putting the token in shell history."
    info "Approve joining nodes in the UI (http://${HA_VIP}:8080/infrastructure) by matching their 6-digit SAS pairing code."
  elif [[ "$HA_ROLE" == "compute" ]]; then
    echo ""
    info "Complete mTLS enrollment if this is a brand-new compute node:"
    echo "  docker compose exec backend node dist/agent/join.js"
    echo "  (Confirm the 6-digit SAS pairing code in http://${HA_VIP}:8080/infrastructure)"
  fi
  exit 0
fi

BACKEND_PORT_VAL="$(read_env_val BACKEND_PORT 4000)"
FRONTEND_PORT_VAL="$(read_env_val FRONTEND_PORT 3000)"
PROXY_HTTP_PORT_VAL="$(read_env_val PROXY_HTTP_PORT 8080)"

check_legacy_core_volume

# ---------------------------------------------------------------------------
# Step 3: Build Compose File List, Persist .env State & Validate
# ---------------------------------------------------------------------------
COMPOSE_FILES=(-f "${ROOT_DIR}/docker-compose.yml")
COMPOSE_FILE_STR="docker-compose.yml"
if [[ "$USE_GPU" == "true" ]]; then
  COMPOSE_FILES+=(-f "${ROOT_DIR}/docker-compose.gpu.yml")
  COMPOSE_FILE_STR="${COMPOSE_FILE_STR}:docker-compose.gpu.yml"
  if [[ -f "${ROOT_DIR}/docker-compose.gpu.local.yml" ]]; then
    COMPOSE_FILES+=(-f "${ROOT_DIR}/docker-compose.gpu.local.yml")
    COMPOSE_FILE_STR="${COMPOSE_FILE_STR}:docker-compose.gpu.local.yml"
  fi
  upsert_env_key "INFINIGPU_ENABLED" "true"
  ensure_env_key "INFINIGPU_HELIOS_ENABLED" "true"
else
  upsert_env_key "INFINIGPU_ENABLED" "false"
  upsert_env_key "INFINIGPU_HELIOS_ENABLED" "false"
  if generate_host_device_overlay "backend" "${ROOT_DIR}/docker-compose.host.local.yml"; then
    COMPOSE_FILES+=(-f "${ROOT_DIR}/docker-compose.host.local.yml")
    COMPOSE_FILE_STR="${COMPOSE_FILE_STR}:docker-compose.host.local.yml"
  fi
fi
if [[ "$MODE" == "dev" ]]; then
  COMPOSE_FILES+=(-f "${ROOT_DIR}/docker-compose.dev.yml")
  COMPOSE_FILE_STR="${COMPOSE_FILE_STR}:docker-compose.dev.yml"
fi
upsert_env_key "COMPOSE_FILE" "$COMPOSE_FILE_STR"

echo "==> 3/7 Validating Docker Compose configuration (${MODE} mode)..."
"${DOCKER_CMD[@]}" compose "${COMPOSE_FILES[@]}" config --quiet
ok "Docker Compose configuration is valid"

# ---------------------------------------------------------------------------
# Step 4: Start Services
# ---------------------------------------------------------------------------
echo "==> 4/7 Starting Infinibay services (${MODE} mode)..."
if [[ "$USE_GPU" == "true" && "$DO_BUILD" == "true" && -x "${ROOT_DIR}/scripts/build-dm-toolchain.sh" ]]; then
  info "Ensuring shared Demantoid compiler toolchain image (infinibay-dm-toolchain:local)..."
  DM_TC_FLAG="--if-missing"
  [[ "$DO_BUILD_FROM_SOURCE" == "true" ]] && DM_TC_FLAG="--force"
  "${ROOT_DIR}/scripts/build-dm-toolchain.sh" "$DM_TC_FLAG"
fi
UP_ARGS=(up -d --remove-orphans)
if [[ "$DO_BUILD" == "true" ]]; then
  UP_ARGS+=(--build)
fi
PREV_BACKEND_ID="$("${DOCKER_CMD[@]}" inspect -f '{{.Id}}' infinibay-backend 2>/dev/null || true)"
"${DOCKER_CMD[@]}" compose "${COMPOSE_FILES[@]}" "${UP_ARGS[@]}"
NEW_BACKEND_ID="$("${DOCKER_CMD[@]}" inspect -f '{{.Id}}' infinibay-backend 2>/dev/null || true)"
if [[ "$USE_GPU" == "true" && -n "$PREV_BACKEND_ID" && -n "$NEW_BACKEND_ID" && "$PREV_BACKEND_ID" != "$NEW_BACKEND_ID" ]]; then
  info "Backend container recreated; recreating GPU sidecars (infinigpu-host, helios-host) to sync network/PID namespace..."
  "${DOCKER_CMD[@]}" compose "${COMPOSE_FILES[@]}" up -d --no-deps --force-recreate infinigpu-host helios-host
fi

if [[ "$MODE" == "dev" ]]; then
  info "Ensuring Infinibay Core build & Prisma schema sync inside dev backend..."
  "${DOCKER_CMD[@]}" compose "${COMPOSE_FILES[@]}" exec -T backend sh -c '
    set -e
    if [ ! -f /workspace/core/dist/index.js ]; then
      (cd /workspace/core && ([ -d node_modules/.bin ] || npm install --no-audit --no-fund) && npm run build)
    fi
    npx prisma generate >/dev/null
    npx prisma migrate deploy
  ' || warn "Backend dev bootstrap is still running in the background; check logs with './dev.sh logs backend'."
fi

# ---------------------------------------------------------------------------
# Step 5: First-Run Database Seed (Super Admin, Roles, Default Department, /setup)
# ---------------------------------------------------------------------------
echo "==> 5/7 Checking initial database bootstrap..."
seed_initial_database "${COMPOSE_FILES[@]}"

# ---------------------------------------------------------------------------
# Step 6: Preflight Check
# ---------------------------------------------------------------------------
if [[ "$RUN_PREFLIGHT" == "true" && "$MODE" == "prod" ]]; then
  echo "==> 6/7 Running production-preflight in backend..."
  PREFLIGHT_OUT="$("${DOCKER_CMD[@]}" compose "${COMPOSE_FILES[@]}" exec -T backend npm run preflight 2>&1 || true)"
  echo "$PREFLIGHT_OUT"
else
  echo "==> 6/7 Skipping production-preflight (mode=${MODE}, preflight=${RUN_PREFLIGHT})"
fi

# ---------------------------------------------------------------------------
# Step 7: VirtIO Drivers for Windows VMs
# ---------------------------------------------------------------------------
if [[ "${SKIP_VIRTIO_DOWNLOAD:-false}" != "true" ]]; then
  echo "==> 7/7 Checking VirtIO drivers for Windows VMs (Linux includes them in kernel)..."
  "${DOCKER_CMD[@]}" compose "${COMPOSE_FILES[@]}" exec -T backend sh -c '
    ISO="/opt/infinibay/iso/permanent/virtio-win.iso"
    if [ -f "$ISO" ]; then
      echo "  [OK] virtio-win.iso already present ($ISO)"
    else
      echo "  Downloading stable virtio-win.iso..."
      mkdir -p /opt/infinibay/iso/permanent
      if curl -fsSL -o "${ISO}.part" "${VIRTIO_WIN_ISO_URL:-https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/stable-virtio/virtio-win.iso}"; then
        mv "${ISO}.part" "$ISO"
        echo "  [OK] virtio-win.iso downloaded to $ISO"
      else
        rm -f "${ISO}.part"
        echo "  [WARN] Could not pre-download virtio-win.iso (will retry automatically when creating a Windows VM)"
      fi
    fi
  ' || true
else
  echo "==> 7/7 Skipping VirtIO driver download (SKIP_VIRTIO_DOWNLOAD=true)"
fi

# ---------------------------------------------------------------------------
# Summary & Next Steps
# ---------------------------------------------------------------------------
INFINIGPU_STATUS="disabled (re-run with --gpu to enable)"
HELIOS_STATUS="disabled"
if [[ "$USE_GPU" == "true" ]]; then
  INFINIGPU_STATUS="starting (check: docker compose logs infinigpu-host)"
  HELIOS_STATUS="starting (check: docker compose logs helios-host)"
  for _ in 1 2 3 4 5; do
    if curl -fsS --max-time 2 http://127.0.0.1:9444/health >/dev/null 2>&1; then
      INFINIGPU_STATUS="healthy (http://127.0.0.1:9444/health)"
    fi
    if curl -fsS --max-time 2 http://127.0.0.1:9454/v1/health >/dev/null 2>&1; then
      HELIOS_STATUS="healthy (http://127.0.0.1:9454/v1/health)"
    fi
    if [[ "$INFINIGPU_STATUS" == healthy* && "$HELIOS_STATUS" == healthy* ]]; then
      break
    fi
    sleep 1
  done
fi

echo ""
echo -e "${C_GREEN}${C_BOLD}Infinibay is ready (${MODE^^} mode):${C_RESET}"
if [[ "$MODE" == "dev" ]]; then
  echo "  Web UI (dev HMR):  http://localhost:${FRONTEND_PORT_VAL}"
  echo "  GraphQL API:       http://localhost:${BACKEND_PORT_VAL}/graphql"
  echo "  Caddy Proxy:       http://localhost:${PROXY_HTTP_PORT_VAL}"
else
  echo "  Web UI (Caddy):    http://localhost:${PROXY_HTTP_PORT_VAL}"
  if [[ -n "$HOST_LAN_IP" && "$HOST_LAN_IP" != "127.0.0.1" ]]; then
    echo "  Web UI (LAN):      http://${HOST_LAN_IP}:${PROXY_HTTP_PORT_VAL}"
  fi
  echo "  GraphQL (Caddy):   http://localhost:${PROXY_HTTP_PORT_VAL}/graphql"
fi
echo "  Hypervisor:        $(read_env_val INFINIBAY_HYPERVISOR hyperion)"
if [[ "$USE_GPU" == "true" ]]; then
  echo "  InfiniGPU Host:    ${INFINIGPU_STATUS}"
  echo "  Helios GPU Host:   ${HELIOS_STATUS}"
fi
echo ""
echo "Next steps:"
if [[ "$SEED_RAN" == "true" && "$ADMIN_EXPLICIT" == "true" ]]; then
  echo -e "  ${C_BOLD}Initial Super Admin credentials:${C_RESET}"
  echo "    Email:    ${ADMIN_EMAIL}"
  if [[ "$ADMIN_PASSWORD_GENERATED" == "true" ]]; then
    echo "    Password: ${ADMIN_PASSWORD}  (auto-generated — save this!)"
  else
    echo "    Password: (the password you passed via --admin-password)"
  fi
  echo ""
fi
if [[ "$MODE" == "dev" ]]; then
  echo "  1. Open http://localhost:${FRONTEND_PORT_VAL}/setup in your browser to create your Super Admin account and finish onboarding."
  echo "  2. Follow live dev logs: ./dev.sh logs"
  echo "  3. Stop dev stack:       ./dev.sh stop"
else
  echo "  1. Open http://localhost:${PROXY_HTTP_PORT_VAL}/setup in your browser to create your Super Admin account and finish onboarding."
  echo "  2. Check container status: docker compose ps"
  echo "  3. Follow logs:            docker compose logs -f"
  echo "  4. Stop stack:             docker compose down"
fi
