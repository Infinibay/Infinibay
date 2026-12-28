#!/bin/sh
set -eu

# Load runtime config persisted by entrypoint.sh (required under enable_script_security,
# because Keepalived strips process environment variables before running track scripts).
if [ -r /run/keepalived/env ]; then
  # shellcheck disable=SC1091
  . /run/keepalived/env
fi

CHECK_URL="${KEEPALIVED_CHECK_URL:-http://127.0.0.1:4000/health}"
CADDY_CHECK_URL="${KEEPALIVED_CADDY_CHECK_URL:-}"

probe_url() {
  url="$1"
  if command -v curl >/dev/null 2>&1; then
    curl -fsS --max-time 2 "$url" >/dev/null 2>&1
  elif command -v wget >/dev/null 2>&1; then
    wget -qO- --timeout=2 "$url" >/dev/null 2>&1
  else
    return 1
  fi
}

probe_url "$CHECK_URL"
if [ -n "$CADDY_CHECK_URL" ]; then
  probe_url "$CADDY_CHECK_URL"
fi
