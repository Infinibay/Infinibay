# Infinibay

Enterprise Virtual Desktop Infrastructure (VDI) platform powered by **Infinibay Core** (`@infinibay/core` / KVM-QEMU), **Infinibay Agent** (`infinibay-agent`), **Harbor UI** (Next.js), PostgreSQL, GraphQL, and optional **InfiniGPU** hardware GPU sharing with **Infinibay Client** (*powered by InfiniGPU*).

---

## Quick Start

### 1. Interactive Installer (Recommended)

Run the unified initializer script — it checks prerequisites (offering to install missing packages on Debian/Ubuntu, Fedora/RHEL, or Arch/CachyOS), generates cryptographically secure secrets in `.env`, and lets you choose **Production** or **Development** mode:

```bash
./infinibay-init.sh
```

### 2. Production Mode

Builds optimized production containers (`docker-compose.yml`), runs Prisma migrations, executes `production-preflight`, and pre-downloads VirtIO drivers for Windows VMs:

```bash
# Standard production deployment
./infinibay-init.sh --prod

# Production with InfiniGPU hardware GPU passthrough
./infinibay-init.sh --prod --gpu

# Non-interactive / CI automation
./infinibay-init.sh --prod --yes
```

### 3. Development Mode (Live Hot-Reload)

Starts the full stack with live `nodemon` backend reload and Next.js HMR (`docker-compose.yml` + `docker-compose.dev.yml`), ensuring **Infinibay Core** (`core/`) is built and Prisma is synced:

```bash
./infinibay-init.sh --dev

# With InfiniGPU passthrough
./infinibay-init.sh --dev --gpu
```

Day-to-day development helpers via `./dev.sh`:

```bash
./dev.sh logs            # Follow live logs (frontend, backend, postgres)
./dev.sh restart backend # Restart a single service
./dev.sh status          # Show container status
./dev.sh stop            # Stop containers (preserves DB and node_modules)
```

### 4. Multi-Vendor GPU Acceleration (NVIDIA, AMD & Intel) & Infinibay Client

When you enable `--gpu`, `./infinibay-init.sh` automatically detects your host GPU and generates `docker-compose.gpu.local.yml`:

- **NVIDIA GPUs:** Automatically stages your host NVIDIA EGL/CUDA/Vulkan libraries and mounts all present `/dev/nvidia*` devices (works with 1 or multiple GPUs).
- **AMD / Intel GPUs:** Uses standard `/dev/dri` with Mesa Vulkan (`RADV`/`ANV`) and VA-API hardware encoding inside Docker — no NVIDIA drivers required.
- Both `infinigpu-host` (`:9444/health`) and `helios-host` (`:9454/v1/health`) start automatically as Docker containers alongside `backend`.

To connect from a workstation with low-latency hardware decoding, audio/mic, and USB redirection, download **Infinibay Client** (*powered by InfiniGPU*) from [GitHub Releases](https://github.com/infinibay/infinibay/releases) (supports `infinibay://connect?...` 1-click links and `.infinibay` files).

---

## AI-Assisted Installation

Prefer to let an AI coding assistant (**Antigravity**, **Claude Code**, **Cursor**, **Gemini CLI**, etc.) inspect your machine, install prerequisites, configure `.env`, and verify the stack for you?

Copy and paste our ready-to-use prompt from **[`docs/AI_INSTALL_PROMPT.md`](./docs/AI_INSTALL_PROMPT.md)** (available in English and Spanish).

---

## Access URLs

| Service | Default URL |
| --- | --- |
| **Unified Web Portal (Caddy)** | `http://localhost:8080` |
| **Web UI (Direct Frontend)** | `http://localhost:3000` |
| **GraphQL API** | `http://localhost:4000/graphql` |
| **Initial Setup Wizard** | `http://localhost:8080/setup` |
| **InfiniGPU Host Health** *(optional)* | `http://127.0.0.1:9444/health` |

---

## Documentation

- **[AI Install Prompt](./docs/AI_INSTALL_PROMPT.md)** — Copy-paste prompt for guided AI-assisted setup (EN / ES)
- **[Quickstart Guide](./docs/QUICKSTART.md)** — Production deployment, Caddy automatic HTTPS, and initial `/setup` walkthrough
- **[IT Administrator Guide](./docs/ADMIN_GUIDE.md)** — Departments, OS ISOs, Blueprints, and employee workspaces
- **[Upgrade & Recovery Guide](./docs/UPGRADE_AND_RECOVERY.md)** — Upgrades, PostgreSQL backups, and diagnostics

---

## Repositories & Versioning

Infinibay coordinates its 7 component repositories through [`release-manifest.json`](./release-manifest.json) (SemVer compatibility ranges + exact locked git tags and commits) and [`scripts/release.sh`](./scripts/release.sh):

```bash
# Clone the platform repo and fetch all pinned component tags for this release
git clone https://github.com/Infinibay/Infinibay.git
cd Infinibay
./scripts/release.sh fetch
./scripts/release.sh check

# Inspect component versions & compatibility ranges
./scripts/release.sh status

# Bump a component repo (version file + commit + git tag + manifest update)
./scripts/release.sh bump backend patch --push

# Build a versioned, self-contained distribution tarball + SHA-256
./scripts/release.sh pack 0.1.0

# Tag the platform repo and publish assets to GitHub Releases
./scripts/release.sh publish 0.1.0 --prerelease
```

- **Platform & Releases:** <https://github.com/Infinibay/Infinibay>
- **Backend:** <https://github.com/Infinibay/backend>
- **Core (`@infinibay/core`):** <https://github.com/Infinibay/core>
- **Frontend (Harbor UI):** <https://github.com/Infinibay/frontend>
- **Agent (`infiniservice`):** <https://github.com/Infinibay/agent>
- **Helios (Virtual GPU / Vulkan / CUDA):** <https://github.com/Infinibay/helios>
- **InfiniGPU & Infinibay Client:** <https://github.com/Infinibay/infinigpu>
- **Hyperion (Pure-Demantoid KVM VMM):** <https://github.com/Infinibay/hyperion>
