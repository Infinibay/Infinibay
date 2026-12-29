#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${ROOT_DIR}/.env"

read_env_var() {
  local var="$1"
  [[ -f "$ENV_FILE" ]] || return 0
  { grep -E "^[[:space:]]*${var}=" "$ENV_FILE" || true; } | tail -n 1 | cut -d= -f2- | tr -d '\r' | sed -E 's/^[[:space:]]*["'\'']?//; s/["'\'']?[[:space:]]*$//'
}

USE_GPU="${INFINIGPU_ENABLED:-$(read_env_var INFINIGPU_ENABLED)}"
if [[ "${1:-}" == "--gpu" ]]; then
  USE_GPU="true"
  shift
fi

COMPOSE_CMD=(docker compose -f "${ROOT_DIR}/docker-compose.yml")
if [[ "$USE_GPU" == "true" ]]; then
  COMPOSE_CMD+=(-f "${ROOT_DIR}/docker-compose.gpu.yml")
  if [[ -f "${ROOT_DIR}/docker-compose.gpu.local.yml" ]]; then
    COMPOSE_CMD+=(-f "${ROOT_DIR}/docker-compose.gpu.local.yml")
  fi
elif [[ -f "${ROOT_DIR}/docker-compose.host.local.yml" ]]; then
  COMPOSE_CMD+=(-f "${ROOT_DIR}/docker-compose.host.local.yml")
fi
COMPOSE_CMD+=(-f "${ROOT_DIR}/docker-compose.dev.yml")

usage() {
  cat <<EOF
Uso: ./dev.sh [--gpu] <comando> [opciones]

Opciones globales:
  --gpu                Incluye docker-compose.gpu.yml para aceleración InfiniGPU

Comandos:
  start [--build]      Levanta Infinibay en modo desarrollo (hot-reload)
  stop                 Detiene los contenedores (conserva BD y node_modules)
  restart [servicio]   Reinicia todos los servicios o uno específico (frontend|backend|infinigpu-host|postgres)
  logs [servicio]      Muestra los logs en vivo
  status               Muestra el estado de los contenedores
  build                Reconstruye las imágenes de desarrollo
  cluster [status]     Muestra el estado del clúster HA (delegado a ./infinibay-cluster.sh)
  ha-lab <acción>      Gestiona el laboratorio HA local (start|stop|status|logs)
EOF
}

check_env_file() {
  local env_file="${ROOT_DIR}/.env"
  if [[ ! -f "$env_file" ]]; then
    echo "Error: No se encontró ${env_file}." >&2
    echo "Ejecuta './infinibay-init.sh --dev' para generar .env con secretos seguros e iniciar en modo desarrollo." >&2
    exit 1
  fi

  local missing=()
  local var val
  for var in DB_PASSWORD TOKENKEY; do
    val="$(read_env_var "$var")"
    if [[ -z "$val" ]]; then
      missing+=("$var")
    fi
  done

  if [[ -z "$(read_env_var INFINIBAY_AGENT_HMAC_SECRET)" && -z "$(read_env_var INFINISERVICE_HMAC_MASTER_SECRET)" ]]; then
    missing+=("INFINIBAY_AGENT_HMAC_SECRET")
  fi

  if [[ ${#missing[@]} -gt 0 ]]; then
    echo "Error: Variables requeridas vacías o faltantes en ${env_file}: ${missing[*]}" >&2
    exit 1
  fi
}

cmd="${1:-}"
shift || true

case "$cmd" in
  start)
    check_env_file
    if [[ "$USE_GPU" == "true" && -x "${ROOT_DIR}/scripts/generate-gpu-overlay.sh" ]]; then
      "${ROOT_DIR}/scripts/generate-gpu-overlay.sh"
      if [[ ! " ${COMPOSE_CMD[*]} " =~ "docker-compose.gpu.local.yml" ]]; then
        COMPOSE_CMD=(docker compose -f "${ROOT_DIR}/docker-compose.yml" -f "${ROOT_DIR}/docker-compose.gpu.yml" -f "${ROOT_DIR}/docker-compose.gpu.local.yml" -f "${ROOT_DIR}/docker-compose.dev.yml")
      fi
    fi
    if [[ "$USE_GPU" == "true" && -x "${ROOT_DIR}/scripts/build-dm-toolchain.sh" ]]; then
      for arg in "$@"; do
        if [[ "$arg" == "--build" ]]; then
          "${ROOT_DIR}/scripts/build-dm-toolchain.sh" --if-missing
          break
        fi
      done
    fi
    echo "Levantando Infinibay en modo desarrollo..."
    "${COMPOSE_CMD[@]}" up -d "$@"
    frontend_port="$(read_env_var FRONTEND_PORT)"
    backend_port="$(read_env_var BACKEND_PORT)"
    frontend_port="${frontend_port:-3000}"
    backend_port="${backend_port:-4000}"
    echo ""
    echo "Web UI:      http://localhost:${frontend_port}"
    echo "GraphQL API: http://localhost:${backend_port}/graphql"
    echo "Ver logs:    ./dev.sh logs"
    ;;
  stop)
    check_env_file
    echo "Deteniendo Infinibay..."
    "${COMPOSE_CMD[@]}" down --remove-orphans "$@"
    ;;
  restart)
    check_env_file
    if [[ "$USE_GPU" == "true" && "${1:-}" == "backend" && $# -eq 1 ]]; then
      "${COMPOSE_CMD[@]}" restart backend
      "${COMPOSE_CMD[@]}" up -d --no-recreate infinigpu-host helios-host
    else
      "${COMPOSE_CMD[@]}" restart "$@"
    fi
    ;;
  logs)
    check_env_file
    "${COMPOSE_CMD[@]}" logs -f --tail=100 "$@"
    ;;
  status|ps)
    check_env_file
    "${COMPOSE_CMD[@]}" ps "$@"
    ;;
  build)
    check_env_file
    if [[ "$USE_GPU" == "true" && -x "${ROOT_DIR}/scripts/build-dm-toolchain.sh" ]]; then
      "${ROOT_DIR}/scripts/build-dm-toolchain.sh" --if-missing
    fi
    "${COMPOSE_CMD[@]}" build "$@"
    ;;
  cluster)
    exec "${ROOT_DIR}/infinibay-cluster.sh" "$@"
    ;;
  ha-lab)
    lab_action="${1:-status}"
    shift || true
    LAB_COMPOSE=(docker compose -f "${ROOT_DIR}/docker-compose.ha-lab.yml")
    case "$lab_action" in
      start)
        check_env_file
        for ha_var in PATRONI_SUPERUSER_PASSWORD PATRONI_REPLICATION_PASSWORD PATRONI_RESTAPI_PASSWORD INFINIBAY_CLUSTER_TOKEN KEEPALIVED_AUTH_PASS; do
          if [[ -z "$(read_env_var "$ha_var")" ]]; then
            echo "${ha_var}=$(openssl rand -hex 16)" >> "$ENV_FILE"
            echo "  [+] Generated ${ha_var} in .env for HA lab"
          fi
        done
        echo "Levantando laboratorio HA local (3x etcd, 2x Patroni, HAProxy, NFSv4, 2x Keepalived, 2x backend, 2x compute)..."
        "${LAB_COMPOSE[@]}" up -d --build "$@"
        "${ROOT_DIR}/infinibay-cluster.sh" --lab status || true
        ;;
      stop)
        echo "Deteniendo laboratorio HA local..."
        "${LAB_COMPOSE[@]}" down --remove-orphans "$@"
        ;;
      status|ps)
        "${LAB_COMPOSE[@]}" ps "$@"
        echo ""
        "${ROOT_DIR}/infinibay-cluster.sh" --lab status || true
        ;;
      logs)
        "${LAB_COMPOSE[@]}" logs -f --tail=100 "$@"
        ;;
      *)
        echo "Uso: ./dev.sh ha-lab <start|stop|status|logs>" >&2
        exit 1
        ;;
    esac
    ;;
  -h|--help|help|"")
    usage
    ;;
  *)
    echo "Comando desconocido: $cmd" >&2
    echo "" >&2
    usage >&2
    exit 1
    ;;
esac
