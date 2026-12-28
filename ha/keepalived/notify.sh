#!/bin/sh
set -eu

# Load runtime config persisted by entrypoint.sh (required under enable_script_security).
if [ -r /run/keepalived/env ]; then
  # shellcheck disable=SC1091
  . /run/keepalived/env
fi

# Keepalived invokes: notify.sh <GROUP|INSTANCE> <NAME> <MASTER|BACKUP|FAULT|STOP> [PRIORITY]
STATE="${3:-UNKNOWN}"
NODE_NAME="${KEEPALIVED_NODE_NAME:-$(hostname)}"
VIP="${KEEPALIVED_VIP:-}"
STATE_DIR="/run/keepalived"
STATE_FILE="${STATE_DIR}/state.json"

mkdir -p "$STATE_DIR"
TS="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
TMP="${STATE_FILE}.tmp.$$"

cat > "$TMP" <<EOF
{"node":"${NODE_NAME}","state":"${STATE}","vip":"${VIP}","updatedAt":"${TS}"}
EOF
mv "$TMP" "$STATE_FILE"
chmod 0644 "$STATE_FILE"

echo "[keepalived] ${TS} node=${NODE_NAME} vip=${VIP} state=${STATE}"
