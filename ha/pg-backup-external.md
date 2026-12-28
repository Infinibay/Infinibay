# Off-Host PostgreSQL Backups & Verified Restore Runbook

In single-node mode (`docker-compose.yml`), `pg-backup` writes daily compressed SQL dumps (`infinibay-YYYYMMDDTHHMMSSZ.sql.gz`) into the Docker volume `infinibay_pgbackups`. If that volume lives on the same physical disk as `infinibay_pgdata`, a disk failure destroys both the database and its backups.

In HA mode (`docker-compose.ha.yml`), `pg-backup` automatically writes to `${INFINIBAY_SHARED_STORAGE}/backups` (shared NFSv4.2/NAS) and connects through `haproxy:5432` so it always backs up the current Patroni primary.

## Option 1: Mount an External Path / NAS Directly

Mount an NFS/SMB share or secondary disk on the host (e.g. `/mnt/backups/infinibay`) and create a small compose override (`docker-compose.backup.override.yml`):

```yaml
services:
  pg-backup:
    volumes:
      - /mnt/backups/infinibay:/backups
```

## Option 2: Off-Site Sync via `ha/pg-backup-sync.sh` (rsync or rclone)

Schedule `ha/pg-backup-sync.sh` via cron or systemd timer on the host to copy backups off-host (e.g., to a remote SSH server, S3/Backblaze B2, or NAS):

```bash
# Example with rclone (S3 / B2 / Wasabi / Google Drive):
PG_BACKUP_SOURCE="/mnt/infinibay-nfs/backups" \
PG_BACKUP_DEST="s3remote:infinibay-backups/prod" \
PG_BACKUP_SYNC_TOOL="rclone" \
./ha/pg-backup-sync.sh

# Example with rsync over SSH:
PG_BACKUP_SOURCE="/mnt/infinibay-nfs/backups" \
PG_BACKUP_DEST="backup@10.0.20.5:/srv/backups/infinibay/" \
PG_BACKUP_SYNC_TOOL="rsync" \
./ha/pg-backup-sync.sh
```

For single-node Docker volume exports without bind-mounting, copy from the volume first:
```bash
docker run --rm -v infinibay_pgbackups:/from:ro -v /tmp/infinibay-backups:/to alpine cp -a /from/. /to/
```

## Verified Restore Procedure

Always test restores on a staging/temporary database before relying on backups:

```bash
# 1. Pick the latest dump
DUMP="/mnt/infinibay-nfs/backups/infinibay-20261218T000000Z.sql.gz"

# 2. Verify gzip integrity
gzip -t "$DUMP"

# 3. Stop backend/frontend so no writes occur during restore
docker compose stop backend frontend

# 4a. Restore in single-node mode:
source .env
gunzip -c "$DUMP" | docker compose exec -T postgres \
  psql -v ON_ERROR_STOP=1 -U "${DB_USER:-infinibay}" -d "${DB_NAME:-infinibay}"

# 4b. Restore in HA mode (run psql from pg-backup or patroni targeting haproxy:5432):
source .env
gunzip -c "$DUMP" | docker compose exec -T pg-backup \
  psql -v ON_ERROR_STOP=1 -h haproxy -p 5432 -U "${DB_USER:-infinibay}" -d "${DB_NAME:-infinibay}"

# 5. Re-apply any pending Prisma migrations and restart
docker compose start backend frontend
```

> **Tip (HA clusters):** `haproxy` does not include `psql`; always invoke `psql` from the `pg-backup` or `patroni` container targeting `-h haproxy -p 5432`. Patroni streams the restored WAL to all replicas automatically.
