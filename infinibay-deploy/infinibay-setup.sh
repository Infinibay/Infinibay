#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${ROOT_DIR}/.env"
USE_GPU=false
RUN_PREFLIGHT=true
INFINIBAY_VERSION_ARG=""

usage() {
  cat <<EOF
Infinibay Commercial Setup (Docker Compose + GHCR)

Usage: ./infinibay-setup.sh [options]

Options:
  --gpu                 Enable /dev/dri passthrough (docker-compose.gpu.yml) for InfiniGPU
  --version <ver>       Pin INFINIBAY_VERSION (default: 1.0.0)
  --no-preflight        Skip running production-preflight after startup
  -h, --help            Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --gpu) USE_GPU=true; shift ;;
    --version)
      if [[ $# -lt 2 ]]; then
        echo "ERROR: --version requires a value." >&2
        exit 1
      fi
      INFINIBAY_VERSION_ARG="$2"
      shift 2
      ;;
    --no-preflight) RUN_PREFLIGHT=false; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
  esac
done

echo "==> 1/5 Checking host prerequisites..."
for bin in docker openssl; do
  if ! command -v "$bin" >/dev/null 2>&1; then
    echo "ERROR: Missing required tool '$bin'." >&2
    exit 1
  fi
done

if ! docker compose version >/dev/null 2>&1; then
  echo "ERROR: 'docker compose' plugin is not available." >&2
  exit 1
fi

if [[ ! -e /dev/kvm ]]; then
  echo "WARNING: /dev/kvm not found. VMs will run without KVM hardware acceleration." >&2
else
  echo "  [OK] /dev/kvm available"
fi

if [[ "$USE_GPU" == "true" ]]; then
  if [[ -d /dev/dri ]]; then
    RENDER_COUNT="$(find /dev/dri -maxdepth 1 -name 'renderD*' 2>/dev/null | wc -l)"
    echo "  [OK] /dev/dri available (${RENDER_COUNT} render node(s))"
  else
    echo "ERROR: --gpu requested but /dev/dri does not exist on this host." >&2
    exit 1
  fi
fi

if command -v modprobe >/dev/null 2>&1 && [[ ! -d /sys/module/br_netfilter ]]; then
  echo "  [INFO] Loading kernel module br_netfilter..."
  if modprobe br_netfilter 2>/dev/null || sudo -n modprobe br_netfilter 2>/dev/null; then
    echo "  [OK] br_netfilter loaded"
  else
    echo "  [WARN] Could not load br_netfilter automatically. Run 'sudo modprobe br_netfilter' if department bridges require DHCP/firewalling." >&2
  fi
fi

echo "==> 2/5 Generating .env with separate 32-byte secrets..."
ensure_env_key() {
  local key="$1"
  local val="$2"
  if [[ ! -f "$ENV_FILE" ]] || ! grep -qE "^${key}=" "$ENV_FILE"; then
    echo "${key}=${val}" >> "$ENV_FILE"
    echo "  [+] Generated ${key}"
  fi
}

touch "$ENV_FILE"
chmod 600 "$ENV_FILE"

ensure_env_key "INFINIBAY_VERSION" "${INFINIBAY_VERSION_ARG:-1.0.0}"
ensure_env_key "DB_NAME" "infinibay"
ensure_env_key "DB_USER" "infinibay"
ensure_env_key "DB_PASSWORD" "$(openssl rand -hex 32)"
ensure_env_key "TOKENKEY" "$(openssl rand -hex 32)"
ensure_env_key "IDENTITY_SECRET_KEY" "$(openssl rand -hex 32)"
if ! grep -qE "^(INFINIBAY_AGENT_HMAC_SECRET|INFINISERVICE_HMAC_MASTER_SECRET)=.+" "$ENV_FILE"; then
  ensure_env_key "INFINIBAY_AGENT_HMAC_SECRET" "$(openssl rand -hex 32)"
elif grep -qE "^INFINISERVICE_HMAC_MASTER_SECRET=.+" "$ENV_FILE" && ! grep -qE "^INFINIBAY_AGENT_HMAC_SECRET=.+" "$ENV_FILE"; then
  echo "  [WARN] Legacy INFINISERVICE_HMAC_MASTER_SECRET preserved in .env (prefer INFINIBAY_AGENT_HMAC_SECRET)." >&2
fi
ensure_env_key "PROXY_HTTP_PORT" "8080"
ensure_env_key "PROXY_HTTPS_PORT" "8443"
ensure_env_key "INFINIBAY_SITE_ADDRESS" ":8080"
ensure_env_key "ALLOWED_ORIGINS" "http://localhost:8080,https://localhost:8443"
ensure_env_key "FRONTEND_URL" "http://localhost:8080"
ensure_env_key "APP_HOST" "localhost"
ensure_env_key "GRAPHIC_HOST" "localhost"

COMPOSE_FILES=(-f "${ROOT_DIR}/docker-compose.yml")
if [[ "$USE_GPU" == "true" ]]; then
  COMPOSE_FILES+=(-f "${ROOT_DIR}/docker-compose.gpu.yml")
fi

echo "==> 3/5 Validating Docker Compose configuration..."
docker compose --env-file "$ENV_FILE" "${COMPOSE_FILES[@]}" config --quiet
echo "  [OK] Configuration valid"

LEGACY_CORE_VOL="$(docker volume ls --format '{{.Name}}' 2>/dev/null | grep -E '(^|_)infinization_data$' | head -n 1 || true)"
if [[ -n "$LEGACY_CORE_VOL" ]] && ! grep -qE "^INFINIBAY_CORE_VOLUME=.+" "$ENV_FILE"; then
  TARGET_HAS_DATA=""
  if docker volume inspect infinibay_core_data >/dev/null 2>&1; then
    TARGET_HAS_DATA="$(docker run --rm -v infinibay_core_data:/d:ro alpine sh -c 'ls -A /d 2>/dev/null | head -n1' 2>/dev/null || true)"
  fi
  if [[ -z "$TARGET_HAS_DATA" ]]; then
    echo "ERROR: Legacy volume '${LEGACY_CORE_VOL}' exists while 'infinibay_core_data' is empty/missing." >&2
    echo "Migrate your VM disks first to avoid hiding existing VMs:" >&2
    echo "  docker volume create infinibay_core_data" >&2
    echo "  docker run --rm -v ${LEGACY_CORE_VOL}:/from:ro -v infinibay_core_data:/to alpine sh -c 'cp -a /from/. /to/'" >&2
    echo "Or pin INFINIBAY_CORE_VOLUME=${LEGACY_CORE_VOL} in .env" >&2
    exit 1
  fi
fi

echo "==> 4/5 Pulling pre-built images and starting Infinibay..."
docker compose --env-file "$ENV_FILE" "${COMPOSE_FILES[@]}" pull
docker compose --env-file "$ENV_FILE" "${COMPOSE_FILES[@]}" up -d

if [[ "$RUN_PREFLIGHT" == "true" ]]; then
  echo "==> 5/5 Running production-preflight in backend..."
  docker compose --env-file "$ENV_FILE" "${COMPOSE_FILES[@]}" exec -T backend npm run preflight || true
fi

# shellcheck disable=SC1090
source "$ENV_FILE"
echo ""
echo "Infinibay is running:"
echo "  Web UI / Proxy: http://localhost:${PROXY_HTTP_PORT:-8080}"
echo "  HTTPS Port:     ${PROXY_HTTPS_PORT:-8443}"
echo "  Version:        ${INFINIBAY_VERSION:-1.0.0}"
