#!/usr/bin/env bash
set -euo pipefail

: "${PATRONI_SCOPE:=infinibay-pg}"
: "${PATRONI_NAME:=$(hostname)}"
: "${PATRONI_CONNECT_ADDRESS:=${PATRONI_NAME}}"
: "${PATRONI_ETCD3_HOSTS:?PATRONI_ETCD3_HOSTS must be set}"
: "${PATRONI_SUPERUSER_PASSWORD:?PATRONI_SUPERUSER_PASSWORD must be set}"
: "${PATRONI_REPLICATION_PASSWORD:?PATRONI_REPLICATION_PASSWORD must be set}"
: "${PATRONI_RESTAPI_USER:=patroni}"
: "${PATRONI_RESTAPI_PASSWORD:?PATRONI_RESTAPI_PASSWORD must be set}"

mkdir -p /var/lib/postgresql/data/pgdata
chmod 0700 /var/lib/postgresql/data/pgdata

# Render patroni.yml safely using Python so special characters in passwords are never mangled.
python3 - <<'PY'
import os
from pathlib import Path

def esc(val: str) -> str:
    return val.replace("\\", "\\\\").replace('"', '\\"')

tmpl = Path("/etc/patroni/patroni.yml.tmpl").read_text(encoding="utf-8")
replacements = {
    "${PATRONI_SCOPE}": os.environ["PATRONI_SCOPE"],
    "${PATRONI_NAME}": os.environ["PATRONI_NAME"],
    "${PATRONI_CONNECT_ADDRESS}": os.environ["PATRONI_CONNECT_ADDRESS"],
    "${PATRONI_ETCD3_HOSTS}": os.environ["PATRONI_ETCD3_HOSTS"],
    "${PATRONI_SUPERUSER_PASSWORD}": esc(os.environ["PATRONI_SUPERUSER_PASSWORD"]),
    "${PATRONI_REPLICATION_PASSWORD}": esc(os.environ["PATRONI_REPLICATION_PASSWORD"]),
    "${PATRONI_RESTAPI_USER}": esc(os.environ.get("PATRONI_RESTAPI_USER", "patroni")),
    "${PATRONI_RESTAPI_PASSWORD}": esc(os.environ["PATRONI_RESTAPI_PASSWORD"]),
}
for k, v in replacements.items():
    tmpl = tmpl.replace(k, v)

out = Path("/tmp/patroni.yml")
out.write_text(tmpl, encoding="utf-8")
os.chmod(out, 0o600)
PY

exec patroni /tmp/patroni.yml
