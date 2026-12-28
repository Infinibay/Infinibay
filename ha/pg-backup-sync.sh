#!/usr/bin/env bash
set -euo pipefail

# Sync Infinibay pg-backup dumps to an external destination (rsync or rclone).
# Required env vars:
#   PG_BACKUP_SOURCE     Local or mounted directory containing infinibay-*.sql.gz
#   PG_BACKUP_DEST       Remote rsync path or rclone remote:bucket/path
# Optional:
#   PG_BACKUP_SYNC_TOOL  "rclone" or "rsync" (auto-detected if unset)

SOURCE="${PG_BACKUP_SOURCE:-}"
DEST="${PG_BACKUP_DEST:-}"
TOOL="${PG_BACKUP_SYNC_TOOL:-}"

if [[ -z "$SOURCE" || -z "$DEST" ]]; then
  echo "Usage: PG_BACKUP_SOURCE=<dir> PG_BACKUP_DEST=<dest> [PG_BACKUP_SYNC_TOOL=rclone|rsync] $0" >&2
  exit 1
fi

if [[ ! -d "$SOURCE" ]]; then
  echo "[pg-backup-sync] ERROR: Source directory does not exist: ${SOURCE}" >&2
  exit 1
fi

if [[ -z "$TOOL" ]]; then
  if command -v rclone >/dev/null 2>&1; then
    TOOL="rclone"
  elif command -v rsync >/dev/null 2>&1; then
    TOOL="rsync"
  else
    echo "[pg-backup-sync] ERROR: Neither rclone nor rsync is installed." >&2
    exit 1
  fi
fi

# Verify latest dump integrity before syncing
LATEST="$(find "$SOURCE" -maxdepth 1 -name 'infinibay-*.sql.gz' -type f -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -n1 | cut -d' ' -f2- || true)"
if [[ -n "$LATEST" ]]; then
  gzip -t "$LATEST"
  echo "[pg-backup-sync] Verified latest dump: $(basename "$LATEST")"
else
  echo "[pg-backup-sync] WARNING: No infinibay-*.sql.gz files found in ${SOURCE}" >&2
fi

case "$TOOL" in
  rclone)
    echo "[pg-backup-sync] Syncing ${SOURCE} -> ${DEST} via rclone..."
    rclone copy --include "infinibay-*.sql.gz" "$SOURCE" "$DEST"
    ;;
  rsync)
    echo "[pg-backup-sync] Syncing ${SOURCE} -> ${DEST} via rsync..."
    rsync -avz --include="infinibay-*.sql.gz" --exclude="*" "${SOURCE%/}/" "$DEST"
    ;;
  *)
    echo "[pg-backup-sync] ERROR: Unsupported PG_BACKUP_SYNC_TOOL='${TOOL}' (expected rclone or rsync)" >&2
    exit 1
    ;;
esac

echo "[pg-backup-sync] Off-host backup sync complete."
