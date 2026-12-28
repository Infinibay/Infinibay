# Infinibay Upgrade & Recovery Guide

This guide covers safe production upgrades, PostgreSQL backup restoration, preflight health verification, and collecting redacted diagnostic bundles for support.

---

## 1. Safe Upgrade Workflow

Before upgrading, notify users of a brief control-plane restart window and confirm a recent database backup exists.

### Step 1: Verify a Fresh Backup

Trigger or check the latest archive in `infinibay_pgbackups`:

```bash
docker compose exec -T pg-backup ls -lh /backups
```

To take an immediate on-demand snapshot before upgrading:

```bash
docker compose exec -T pg-backup sh -c 'pg_dump --no-owner --no-acl | gzip -9 > "/backups/infinibay-pre-upgrade-$(date -u +%Y%m%dT%H%M%SZ).sql.gz"'
```

### Step 2: Pull New Images and Restart Services

Standard deployment:

```bash
docker compose pull && docker compose up -d
```

GPU-enabled deployment (InfiniGPU):

```bash
docker compose -f docker-compose.yml -f docker-compose.gpu.yml pull && \
docker compose -f docker-compose.yml -f docker-compose.gpu.yml up -d
```

> **Automatic Migrations:** On startup, `infinibay-backend` runs `npx prisma migrate deploy` automatically before accepting traffic.

### Step 3: Verify Health

Confirm all containers are running and healthy, then run the preflight check:

```bash
docker compose ps
docker compose exec -T backend npm run preflight
```

---

## 2. Restoring PostgreSQL from `infinibay_pgbackups`

Automated backups are stored as gzipped SQL dumps (`infinibay-<YYYYMMDDTHHMMSSZ>.sql.gz`) inside the `infinibay_pgbackups` volume mounted at `/backups` in `infinibay-pg-backup`.

### Step 1: List Available Backups

```bash
docker compose exec -T pg-backup ls -lht /backups
```

Identify the target file, for example `infinibay-20261215T000000Z.sql.gz`.

### Step 2: Stop Application Writers

Stop the backend so no connections write to the database during restore:

```bash
docker compose stop backend frontend
```

### Step 3: Restore the Database

Replace `<BACKUP_FILE>` with your chosen filename and `<DB_USER>` / `<DB_NAME>` with your `.env` values (both default to `infinibay`):

```bash
BACKUP_FILE="infinibay-20261215T000000Z.sql.gz"

# Recreate the target database cleanly
docker compose exec -T postgres psql -U "${DB_USER:-infinibay}" -d postgres -c \
  "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '${DB_NAME:-infinibay}' AND pid <> pg_backend_pid();"
docker compose exec -T postgres psql -U "${DB_USER:-infinibay}" -d postgres -c \
  "DROP DATABASE IF EXISTS ${DB_NAME:-infinibay};"
docker compose exec -T postgres psql -U "${DB_USER:-infinibay}" -d postgres -c \
  "CREATE DATABASE ${DB_NAME:-infinibay};"

# Stream the compressed backup into PostgreSQL
docker compose exec -T pg-backup gunzip -c "/backups/${BACKUP_FILE}" \
  | docker compose exec -T postgres psql -U "${DB_USER:-infinibay}" -d "${DB_NAME:-infinibay}" --set ON_ERROR_STOP=1
```

### Step 4: Restart Services and Verify

```bash
docker compose up -d
docker compose exec -T backend npm run preflight
```

> **Important:** Make sure your `.env` file retains the original `IDENTITY_SECRET_KEY` and `TOKENKEY` values from when the backup was taken so encrypted directory credentials remain readable.

---

## 3. Running `production-preflight`

`production-preflight` validates your environment configuration, secret strength and separation, database connectivity and Prisma migrations, storage configuration, and cluster node capacity.

### Standard Check

```bash
docker compose exec -T backend npm run preflight
```

### Strict Mode (Recommended Before Go-Live or CI Gates)

Treats warnings (such as missing optional security hardening or insufficient online nodes) as failures:

```bash
docker compose exec -T backend npm run preflight:strict
```

### JSON Output (For Automation & Monitoring)

```bash
docker compose exec -T backend npm run preflight -- --json
```

### Understanding Results

| Status | Meaning | Action |
| :--- | :--- | :--- |
| `pass` | Check succeeded | No action needed |
| `warn` | Suboptimal setting for production | Review and remediate before scaling |
| `fail` | Blocking configuration or health error | Fix immediately before serving users |

---

## 4. Generating a Support Diagnostic Bundle

When opening a support ticket or investigating an incident, run the bundled diagnostic collector:

```bash
./infinibay-support-bundle.sh
```

This produces a private archive (`chmod 600`) in the current directory:

```text
./infinibay-support-<YYYYMMDDTHHMMSSZ>.tar.gz
```

### What Is Collected

- **`host-info.txt`** — UTC timestamp, Linux kernel version, Docker / Docker Compose versions, `/dev/kvm` and `/dev/dri` device permissions.
- **`compose-ps.txt`** — Current status and health of all Infinibay containers.
- **`logs-<service>.txt`** — Last 300 log lines for `postgres`, `backend`, `frontend`, `caddy`, and `pg-backup`.
- **`preflight.json`** — Machine-readable output of `production-preflight --json`.

### Built-In Secret Redaction

The script automatically scrubs sensitive fields (`password`, `token`, `secret`, and `authorization` values) from all service logs and replaces them with `[REDACTED]`, and never copies your `.env` file into the bundle. Review the archive if your organization has additional compliance requirements before sharing it with Infinibay Support.
