#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${ROOT_DIR}/.env"

LAB_MODE=false
CMD="status"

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

usage() {
  cat <<EOF
Infinibay Cluster Status CLI

Usage: ./infinibay-cluster.sh [--lab] <command>

Options:
  --lab       Inspect the local HA simulation lab (docker-compose.ha-lab.yml)
  -h, --help  Show this help message

Commands:
  status      Summarize VIP owner, etcd quorum, Patroni primary/replica + lag,
              compute nodes, and shared storage health (default)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --lab) LAB_MODE=true; shift ;;
    status) CMD="status"; shift ;;
    -h|--help|help) usage; exit 0 ;;
    *) echo "Unknown option or command: $1" >&2; usage >&2; exit 1 ;;
  esac
done

read_env_var() {
  local key="$1"
  local fallback="${2:-}"
  if [[ ! -f "$ENV_FILE" ]]; then
    echo "$fallback"
    return 0
  fi
  local val
  val="$(grep -E "^[[:space:]]*${key}=" "$ENV_FILE" | tail -n 1 | cut -d= -f2- | tr -d '\r' | sed -E 's/^[[:space:]]*["'\'']?//; s/["'\'']?[[:space:]]*$//' || true)"
  echo "${val:-$fallback}"
}

CLUSTER_MODE="$(read_env_var INFINIBAY_CLUSTER_MODE single)"
VIP_ADDR="$(read_env_var INFINIBAY_VIP "")"
SHARED_STORAGE="$(read_env_var INFINIBAY_SHARED_STORAGE "")"
ETCD_ENDPOINTS="$(read_env_var INFINIBAY_ETCD_ENDPOINTS "http://127.0.0.1:2379")"
PATRONI_URL="$(read_env_var INFINIBAY_PATRONI_URL "http://127.0.0.1:8008")"
PATRONI_URLS="$(read_env_var INFINIBAY_PATRONI_URLS "")"
PATRONI_API_USER="$(read_env_var PATRONI_RESTAPI_USER "patroni")"
PATRONI_API_PASS="$(read_env_var PATRONI_RESTAPI_PASSWORD "")"
DB_USER_VAL="$(read_env_var DB_USER "infinibay")"
DB_NAME_VAL="$(read_env_var DB_NAME "infinibay")"

if [[ "$LAB_MODE" == "true" ]]; then
  CLUSTER_MODE="ha (local-lab)"
  VIP_ADDR="$(read_env_var HA_LAB_VIP "172.28.0.50")"
  PATRONI_URLS="http://127.0.0.1:8108,http://127.0.0.1:8208"
fi

check_vip_owner() {
  if [[ "$LAB_MODE" == "true" ]]; then
    local owner="none"
    for c in infinibay-lab-keepalived1 infinibay-lab-keepalived2; do
      if docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$c"; then
        if docker exec "$c" ip -4 addr show eth0 2>/dev/null | grep -qF "inet ${VIP_ADDR}/"; then
          owner="${c#infinibay-lab-}"
          break
        fi
      fi
    done
    if [[ "$owner" != "none" ]]; then
      echo -e "${C_GREEN}${VIP_ADDR} (owner: ${owner})${C_RESET}"
    else
      echo -e "${C_YELLOW}${VIP_ADDR} (no active owner detected)${C_RESET}"
    fi
    return
  fi

  if [[ -z "$VIP_ADDR" ]]; then
    echo -e "${C_BLUE}N/A (single-node mode)${C_RESET}"
    return
  fi

  if ip -4 addr show 2>/dev/null | grep -qF "inet ${VIP_ADDR}/"; then
    echo -e "${C_GREEN}${VIP_ADDR} (owner: $(hostname) [LOCAL])${C_RESET}"
  elif docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "infinibay-keepalived"; then
    local st
    st="$(docker exec infinibay-keepalived cat /run/keepalived/state.json 2>/dev/null || true)"
    if [[ -n "$st" ]]; then
      echo -e "${C_YELLOW}${VIP_ADDR} (keepalived state: ${st})${C_RESET}"
    else
      echo -e "${C_YELLOW}${VIP_ADDR} (held by peer control-plane node)${C_RESET}"
    fi
  else
    echo -e "${C_RED}${VIP_ADDR} (keepalived not running)${C_RESET}"
  fi
}

check_etcd_quorum() {
  if [[ "$LAB_MODE" != "true" && "$CLUSTER_MODE" != "ha" ]]; then
    echo -e "${C_BLUE}N/A (single-node mode)${C_RESET}"
    return
  fi

  local total=0
  local healthy=0

  if [[ "$LAB_MODE" == "true" ]]; then
    for c in infinibay-lab-etcd1 infinibay-lab-etcd2 infinibay-lab-etcd3; do
      total=$((total + 1))
      if docker exec "$c" etcdctl --endpoints=http://127.0.0.1:2379 endpoint health >/dev/null 2>&1; then
        healthy=$((healthy + 1))
      fi
    done
  else
    local IFS=','
    for ep in $ETCD_ENDPOINTS; do
      ep="$(echo "$ep" | tr -d '[:space:]')"
      [[ -z "$ep" ]] && continue
      total=$((total + 1))
      if curl -fsS --max-time 2 "${ep%/}/health" 2>/dev/null | grep -q '"health":"true"'; then
        healthy=$((healthy + 1))
      fi
    done
  fi

  if [[ $total -eq 0 ]]; then
    echo -e "${C_BLUE}N/A${C_RESET}"
  elif [[ $healthy -eq $total ]]; then
    echo -e "${C_GREEN}${healthy}/${total} — Healthy${C_RESET}"
  elif [[ $healthy -gt $((total / 2)) ]]; then
    echo -e "${C_YELLOW}${healthy}/${total} — Degraded (no tolerance for another failure)${C_RESET}"
  else
    echo -e "${C_RED}${healthy}/${total} — No quorum (read-only)${C_RESET}"
  fi
}

check_patroni() {
  if [[ "$LAB_MODE" != "true" && "$CLUSTER_MODE" != "ha" ]]; then
    local pg_st
    pg_st="$(docker inspect -f '{{.State.Status}}' infinibay-postgres 2>/dev/null || echo 'not running')"
    if [[ "$pg_st" == "running" ]]; then
      echo -e "${C_GREEN}Standalone postgres:17 (running)${C_RESET}"
    else
      echo -e "${C_BLUE}Standalone postgres:17 (${pg_st})${C_RESET}"
    fi
    return
  fi

  local urls=()
  if [[ -n "$PATRONI_URLS" ]]; then
    local IFS=','
    for u in $PATRONI_URLS; do
      u="$(echo "$u" | tr -d '[:space:]')"
      [[ -n "$u" ]] && urls+=("$u")
    done
  else
    urls=("$PATRONI_URL")
  fi

  local curl_auth=()
  if [[ -n "$PATRONI_API_PASS" ]]; then
    curl_auth=(-u "${PATRONI_API_USER}:${PATRONI_API_PASS}")
  fi

  local cluster_json=""
  for u in "${urls[@]}"; do
    cluster_json="$(curl -fsS --max-time 2 "${curl_auth[@]}" "${u%/}/cluster" 2>/dev/null || true)"
    [[ -n "$cluster_json" ]] && break
  done

  if [[ -z "$cluster_json" ]]; then
    echo -e "${C_RED}Unreachable (Patroni API not responding)${C_RESET}"
    return
  fi

  if command -v python3 >/dev/null 2>&1; then
    python3 -c '
import json, sys
data = json.loads(sys.argv[1])
members = data.get("members", [])
parts = []
for m in members:
    name = m.get("name", "?")
    role = m.get("role", "?")
    state = m.get("state", "?")
    lag = m.get("lag")
    if role == "leader":
        parts.append(f"primary={name}({state})")
    else:
        lag_str = f" lag={lag}B" if isinstance(lag, (int, float)) else ""
        parts.append(f"replica={name}({state}{lag_str})")
print(" | ".join(parts) if parts else "no members")
' "$cluster_json"
  else
    echo "$cluster_json" | head -c 160
  fi
}

check_compute_nodes() {
  # Query cluster-wide Node table when a local Postgres/Patroni container is reachable
  local pg_container=""
  if [[ "$LAB_MODE" == "true" ]]; then
    for c in infinibay-lab-patroni1 infinibay-lab-patroni2; do
      if docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$c"; then
        pg_container="$c"
        break
      fi
    done
  else
    for c in infinibay-patroni infinibay-postgres; do
      if docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$c"; then
        pg_container="$c"
        break
      fi
    done
  fi

  if [[ -n "$pg_container" ]]; then
    local db_nodes
    db_nodes="$(docker exec "$pg_container" psql -U "$DB_USER_VAL" -d "$DB_NAME_VAL" -tAc \
      "SELECT name || ':' || CASE WHEN \"maintenanceMode\" THEN 'maintenance' ELSE status END FROM \"Node\" ORDER BY name;" 2>/dev/null | tr -d '\r' | awk 'NR>1{printf ", "} {printf "%s", $0}' || true)"
    if [[ -n "$db_nodes" ]]; then
      echo -e "${C_GREEN}${db_nodes}${C_RESET}"
      return
    fi
  fi

  if [[ "$LAB_MODE" == "true" ]]; then
    local summary=()
    for c in infinibay-lab-compute1 infinibay-lab-compute2; do
      local st
      st="$(docker inspect -f '{{.State.Status}}' "$c" 2>/dev/null || echo 'stopped')"
      summary+=("${c#infinibay-lab-}:${st}")
    done
    echo "${summary[*]}"
    return
  fi

  local running
  running="$(docker ps --filter "name=infinibay-compute" --format "{{.Names}}({{.Status}})" 2>/dev/null | paste -sd ', ' - || true)"
  if [[ -n "$running" ]]; then
    echo -e "${C_GREEN}${running}${C_RESET}"
  else
    echo -e "${C_YELLOW}No local compute-agent container running (port 9445)${C_RESET}"
  fi
}

check_shared_storage() {
  if [[ "$LAB_MODE" == "true" ]]; then
    local nfs_st
    nfs_st="$(docker inspect -f '{{.State.Status}}' infinibay-lab-nfs 2>/dev/null || echo 'stopped')"
    if [[ "$nfs_st" == "running" ]]; then
      echo -e "${C_GREEN}Lab NFSv4.2 server running (ha_lab_shared)${C_RESET}"
    else
      echo -e "${C_RED}Lab NFSv4.2 server ${nfs_st}${C_RESET}"
    fi
    return
  fi

  if [[ -z "$SHARED_STORAGE" ]]; then
    echo -e "${C_BLUE}Local volumes (no INFINIBAY_SHARED_STORAGE configured)${C_RESET}"
    return
  fi

  if [[ ! -d "$SHARED_STORAGE" ]]; then
    echo -e "${C_RED}${SHARED_STORAGE} — MISSING / NOT MOUNTED${C_RESET}"
    return
  fi

  local df_line fs_type avail size
  df_line="$(df -hT "$SHARED_STORAGE" 2>/dev/null | tail -n 1 || true)"
  fs_type="$(echo "$df_line" | awk '{print $2}')"
  size="$(echo "$df_line" | awk '{print $3}')"
  avail="$(echo "$df_line" | awk '{print $5}')"
  if [[ "$fs_type" == "nfs" ]]; then
    echo -e "${C_YELLOW}${SHARED_STORAGE} (${fs_type} — WARNING: use NFSv4.2 for file locking) ${avail} free / ${size}${C_RESET}"
  else
    echo -e "${C_GREEN}${SHARED_STORAGE} (${fs_type:-mounted}) — ${avail:-?} free / ${size:-?}${C_RESET}"
  fi
}

echo -e "${C_BOLD}Infinibay Cluster Status (${CLUSTER_MODE})${C_RESET}"
echo "------------------------------------------------------------"
printf "  %-18s %b\n" "VIP:" "$(check_vip_owner)"
printf "  %-18s %b\n" "etcd Quorum:" "$(check_etcd_quorum)"
printf "  %-18s %b\n" "PostgreSQL HA:" "$(check_patroni)"
printf "  %-18s %b\n" "Compute Nodes:" "$(check_compute_nodes)"
printf "  %-18s %b\n" "Shared Storage:" "$(check_shared_storage)"
echo "------------------------------------------------------------"
