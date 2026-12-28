#!/bin/sh
set -eu

# PATRONI_NODES is a comma-separated list of hostnames or IPs running Patroni
# (e.g. "10.0.10.11,10.0.10.12" or "patroni1,patroni2").
PATRONI_NODES="${PATRONI_NODES:-patroni}"
PATRONI_PG_PORT="${PATRONI_PG_PORT:-5432}"
PATRONI_API_PORT="${PATRONI_API_PORT:-8008}"

PRIMARY_LINES=""
REPLICA_LINES=""
IDX=1

OLD_IFS="$IFS"
IFS=","
for raw_node in $PATRONI_NODES; do
  node="$(printf '%s' "$raw_node" | tr -d '[:space:]')"
  [ -z "$node" ] && continue
  PRIMARY_LINES="${PRIMARY_LINES}    server pg${IDX} ${node}:${PATRONI_PG_PORT} maxconn 200 check port ${PATRONI_API_PORT}\n"
  REPLICA_LINES="${REPLICA_LINES}    server pg${IDX} ${node}:${PATRONI_PG_PORT} maxconn 200 check port ${PATRONI_API_PORT}\n"
  IDX=$((IDX + 1))
done
IFS="$OLD_IFS"

if [ -z "$PRIMARY_LINES" ]; then
  echo "[haproxy-entrypoint] ERROR: PATRONI_NODES produced no backends" >&2
  exit 1
fi

awk -v p="$PRIMARY_LINES" -v r="$REPLICA_LINES" '
  /__PATRONI_PRIMARY_SERVERS__/ { printf "%s", p; next }
  /__PATRONI_REPLICA_SERVERS__/ { printf "%s", r; next }
  { print }
' /usr/local/etc/haproxy/haproxy.cfg.tmpl > /tmp/haproxy.cfg

exec haproxy -W -db -f /tmp/haproxy.cfg
