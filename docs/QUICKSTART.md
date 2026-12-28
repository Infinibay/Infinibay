# Infinibay Quickstart Guide

Deploy a production-ready Infinibay virtual desktop server in about 5 minutes using Docker Compose.

---

## Prerequisites

- **OS:** Linux host (Ubuntu 22.04+ / Debian 12+ / RHEL 9+ recommended)
- **Virtualization:** Hardware virtualization enabled in BIOS/UEFI (`/dev/kvm` present)
- **Software:**
  - Docker Engine 24+ with the `docker compose` plugin
  - `openssl` (used to generate cryptographically secure secrets)
- **Hardware (minimum):** 4 vCPU, 16 GB RAM, 100 GB free disk space
- **Optional GPU (InfiniGPU):** Linux DRI render nodes available under `/dev/dri/renderD*`

---

## Step 1: Initialize and Start Infinibay

From the Infinibay installation directory, run the initializer script:

```bash
./infinibay-init.sh
```

For hosts with hardware GPUs ready for **InfiniGPU** passthrough, add `--gpu`:

```bash
./infinibay-init.sh --gpu
```

### What `./infinibay-init.sh` Does

1. **Verifies host prerequisites** (`docker`, `docker compose`, `openssl`, `curl`, `/dev/kvm`, `/dev/net/tun`, `/dev/dri` when `--gpu` is passed, and kernel modules `br_netfilter`, `vhost_net`, `vhost_vsock`, `udmabuf`).
2. **Generates `.env` (`chmod 600`)** with unique, random secrets (`DB_PASSWORD`, `TOKENKEY`, `IDENTITY_SECRET_KEY`, `INFINIBAY_AGENT_HMAC_SECRET`), detects LAN IP & port conflicts (auto-picking free ports if `8080` is occupied), and persists `COMPOSE_FILE`.
3. **Configures multi-vendor GPU support** (when `--gpu` is enabled): runs `scripts/generate-gpu-overlay.sh` to generate `docker-compose.gpu.local.yml` for NVIDIA (1+ GPUs), AMD, or Intel GPUs automatically.
4. **Starts the full stack:**
   - `infinibay-postgres` (PostgreSQL 17 database)
   - `infinibay-pg-backup` (automated daily database backups to `infinibay_pgbackups`)
   - `infinibay-backend` (runs Prisma migrations, stages guest agents, and starts the API & **Infinibay Core** / **Hyperion** VM orchestrator)
   - `infinibay-frontend` (Next.js + **Harbor UI** web application)
   - `infinibay-proxy` (Caddy unified reverse proxy)
   - `infinibay-infinigpu-host` & `infinibay-helios-host` *(when `--gpu` is enabled)*
5. **Initializes the database** (only when 0 users exist): seeds your initial `SUPER_ADMIN` account, RBAC roles, `Default` department network, and opens `/setup`.
6. **Runs `production-preflight`** and pre-downloads `virtio-win.iso` for Windows VMs.

> **Useful flags:**
> - `--build` — Rebuild container images locally before starting.
> - `--no-preflight` — Skip the post-startup preflight check.

Once complete, verify all services are healthy:

```bash
docker compose ps
```

By default, Infinibay is immediately reachable on your local host or LAN at:

- **Unified Web Portal (Caddy):** `http://localhost:8080`
- **Direct Frontend:** `http://localhost:3000`
- **GraphQL API:** `http://localhost:4000/graphql`

---

## Step 2: Enable Automatic HTTPS with Caddy (Production)

Infinibay ships with a preconfigured `Caddyfile` that routes frontend pages, GraphQL, WebSockets, ISO uploads, and scripts through a single domain with automatic Let's Encrypt TLS certificates.

1. Point a DNS `A` (or `AAAA`) record for your domain (for example, `vdi.yourcompany.com`) to your Infinibay host and open ports **80** and **443** in your firewall.
2. Update `.env` with your public domain:

```env
INFINIBAY_SITE_ADDRESS=vdi.yourcompany.com
PROXY_HTTP_PORT=80
PROXY_HTTPS_PORT=443
APP_HOST=vdi.yourcompany.com
GRAPHIC_HOST=vdi.yourcompany.com
FRONTEND_URL=https://vdi.yourcompany.com
ALLOWED_ORIGINS=https://vdi.yourcompany.com
NEXT_PUBLIC_BACKEND_HOST=https://vdi.yourcompany.com
NEXT_PUBLIC_GRAPHQL_API_URL=https://vdi.yourcompany.com/graphql
```

3. Update the Caddy port mapping in `docker-compose.yml` (or an override file) so port `80` maps to `80` for ACME HTTP-01 validation, then apply the changes:

```bash
docker compose up -d
```

Caddy automatically provisions and renews TLS certificates and stores them in the persistent `infinibay_caddy_data` volume.

---

## Step 3: Complete the Initial `/setup` Walkthrough

1. Open your browser and navigate to `http://<your-host>:8080/setup` (or `https://vdi.yourcompany.com/setup`).
2. **Create the Super Administrator account:** Enter your administrator name, email address, and a strong password.
3. **Review environment basics:** Confirm your organization details and default host settings.
4. **Sign in to the Admin Console:** After setup completes, you will be redirected to sign in and land on the Overview dashboard.

---

## Next Steps

- Read the **[IT Administrator Guide](./ADMIN_GUIDE.md)** to configure Departments, upload OS images, build Blueprints, and invite employees to `/workspace`.
- Bookmark the **[Upgrade & Recovery Guide](./UPGRADE_AND_RECOVERY.md)** for routine updates, backup restores, and support diagnostics.
