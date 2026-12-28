#!/usr/bin/env bash
set -euo pipefail

DB_USER="${DB_USER:-infinibay}"
DB_NAME="${DB_NAME:-infinibay}"
DB_PASSWORD="${DB_PASSWORD:?DB_PASSWORD must be set}"

# Escape single quotes for SQL string literal
ESCAPED_PW="${DB_PASSWORD//\'/\'\'}"

psql -v ON_ERROR_STOP=1 --username postgres --dbname postgres <<-EOSQL
DO \$\$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = '${DB_USER}') THEN
    EXECUTE format('CREATE ROLE %I LOGIN PASSWORD %L', '${DB_USER}', '${ESCAPED_PW}');
  ELSE
    EXECUTE format('ALTER ROLE %I WITH LOGIN PASSWORD %L', '${DB_USER}', '${ESCAPED_PW}');
  END IF;
END
\$\$;
EOSQL

if ! psql -tAc "SELECT 1 FROM pg_database WHERE datname='${DB_NAME}'" --username postgres --dbname postgres | grep -q 1; then
  createdb --username postgres --owner="${DB_USER}" "${DB_NAME}"
fi

echo "[patroni-post-init] Ensured role '${DB_USER}' and database '${DB_NAME}'."
