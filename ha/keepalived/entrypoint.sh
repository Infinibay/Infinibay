#!/bin/sh
set -eu

: "${KEEPALIVED_VIP:?KEEPALIVED_VIP must be set}"
: "${KEEPALIVED_INTERFACE:?KEEPALIVED_INTERFACE must be set}"
: "${KEEPALIVED_AUTH_PASS:?KEEPALIVED_AUTH_PASS must be set}"

KEEPALIVED_PRIORITY="${KEEPALIVED_PRIORITY:-100}"
KEEPALIVED_ROUTER_ID="${KEEPALIVED_ROUTER_ID:-51}"
KEEPALIVED_VIP_CIDR="${KEEPALIVED_VIP_CIDR:-24}"
KEEPALIVED_NODE_NAME="${KEEPALIVED_NODE_NAME:-$(hostname)}"
KEEPALIVED_UNICAST_PEERS="${KEEPALIVED_UNICAST_PEERS:-}"
KEEPALIVED_UNICAST_SRC_IP="${KEEPALIVED_UNICAST_SRC_IP:-}"
KEEPALIVED_CHECK_URL="${KEEPALIVED_CHECK_URL:-http://127.0.0.1:4000/health}"
KEEPALIVED_CADDY_CHECK_URL="${KEEPALIVED_CADDY_CHECK_URL:-}"

# VRRP auth_pass is truncated to 8 characters by RFC 3768 / keepalived
AUTH_PASS_8="$(printf '%s' "$KEEPALIVED_AUTH_PASS" | cut -c1-8)"

mkdir -p /run/keepalived /etc/keepalived

# Persist env for track/notify scripts (enable_script_security strips process env).
# Shell-quote values safely using single quotes.
sh_quote() {
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}
{
  printf 'KEEPALIVED_NODE_NAME=%s\n' "$(sh_quote "$KEEPALIVED_NODE_NAME")"
  printf 'KEEPALIVED_VIP=%s\n' "$(sh_quote "$KEEPALIVED_VIP")"
  printf 'KEEPALIVED_CHECK_URL=%s\n' "$(sh_quote "$KEEPALIVED_CHECK_URL")"
  printf 'KEEPALIVED_CADDY_CHECK_URL=%s\n' "$(sh_quote "$KEEPALIVED_CADDY_CHECK_URL")"
} > /run/keepalived/env
chmod 0600 /run/keepalived/env

UNICAST_BLOCK=""
if [ -n "$KEEPALIVED_UNICAST_PEERS" ]; then
  if [ -n "$KEEPALIVED_UNICAST_SRC_IP" ]; then
    UNICAST_BLOCK="    unicast_src_ip ${KEEPALIVED_UNICAST_SRC_IP}
"
  fi
  UNICAST_BLOCK="${UNICAST_BLOCK}    unicast_peer {
"
  OLD_IFS="$IFS"
  IFS=","
  for peer in $KEEPALIVED_UNICAST_PEERS; do
    p="$(printf '%s' "$peer" | tr -d '[:space:]')"
    [ -z "$p" ] && continue
    UNICAST_BLOCK="${UNICAST_BLOCK}        ${p}
"
  done
  IFS="$OLD_IFS"
  UNICAST_BLOCK="${UNICAST_BLOCK}    }
"
fi

# Literal substitution via awk (avoids sed delimiter / '&' / '\' injection bugs)
awk \
  -v node_name="$KEEPALIVED_NODE_NAME" \
  -v iface="$KEEPALIVED_INTERFACE" \
  -v router_id="$KEEPALIVED_ROUTER_ID" \
  -v priority="$KEEPALIVED_PRIORITY" \
  -v auth_pass="$AUTH_PASS_8" \
  -v vip="$KEEPALIVED_VIP" \
  -v cidr="$KEEPALIVED_VIP_CIDR" \
  -v ub="$UNICAST_BLOCK" '
  function replace_all(str, pat, rep,    idx, out, plen) {
    out = ""
    plen = length(pat)
    while ((idx = index(str, pat)) > 0) {
      out = out substr(str, 1, idx - 1) rep
      str = substr(str, idx + plen)
    }
    return out str
  }
  {
    line = $0
    line = replace_all(line, "${KEEPALIVED_NODE_NAME}", node_name)
    line = replace_all(line, "${KEEPALIVED_INTERFACE}", iface)
    line = replace_all(line, "${KEEPALIVED_ROUTER_ID}", router_id)
    line = replace_all(line, "${KEEPALIVED_PRIORITY}", priority)
    line = replace_all(line, "${KEEPALIVED_AUTH_PASS}", auth_pass)
    line = replace_all(line, "${KEEPALIVED_VIP}", vip)
    line = replace_all(line, "${KEEPALIVED_VIP_CIDR}", cidr)
    if (line == "${KEEPALIVED_UNICAST_BLOCK}") {
      printf "%s", ub
    } else {
      print line
    }
  }
' /etc/keepalived/keepalived.conf.tmpl > /etc/keepalived/keepalived.conf
chmod 0600 /etc/keepalived/keepalived.conf

exec keepalived --dont-fork --log-console --use-file=/etc/keepalived/keepalived.conf
