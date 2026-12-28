#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TS="$(date -u +%Y%m%dT%H%M%SZ)"
OUT_FILE="${ROOT_DIR}/infinibay-support-${TS}.tar.gz"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "Recolectando diagnóstico de Infinibay (sin secretos)..."

{
  echo "Timestamp: $(date -u -Iseconds)"
  echo "Kernel: $(uname -a)"
  echo "Docker: $(docker --version 2>&1 || true)"
  echo "Compose: $(docker compose version 2>&1 || true)"
  echo "KVM: $(ls -la /dev/kvm 2>&1 || true)"
  echo "DRI: $(ls -la /dev/dri 2>&1 || true)"
} > "${TMP_DIR}/host-info.txt"

(cd "$ROOT_DIR" && docker compose ps 2>&1 || true) > "${TMP_DIR}/compose-ps.txt"

for svc in postgres backend frontend caddy pg-backup; do
  (cd "$ROOT_DIR" && docker compose logs --tail=300 "$svc" 2>&1 || true) \
    | sed -E 's/(password|token|secret|authorization)[=: ]+[^ ,"\x27]+/\1=[REDACTED]/gi' \
    > "${TMP_DIR}/logs-${svc}.txt"
done

(cd "$ROOT_DIR" && docker compose exec -T backend npm run preflight -- --json 2>&1 || true) \
  > "${TMP_DIR}/preflight.json"

tar -czf "$OUT_FILE" -C "$TMP_DIR" .
chmod 600 "$OUT_FILE"
echo "Bundle de soporte creado en: ${OUT_FILE}"
