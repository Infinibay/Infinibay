<p align="center">
  <a href="https://www.infinibay.net">
    <img src="./docs/assets/logo.svg" alt="Infinibay Logo" width="88" height="88" />
  </a>
</p>

<h1 align="center">Infinibay</h1>

<p align="center">
  <strong>Open-source, self-hosted Virtual Desktop Infrastructure (VDI) with native 60 FPS shared GPU streaming.</strong><br />
  Deploy Windows 11, Ubuntu &amp; Fedora virtual desktops on your own Linux servers in 5 minutes — <strong>$0 per seat</strong> under AGPL-3.0.
</p>

<p align="center">
  <a href="https://www.infinibay.net"><img src="https://img.shields.io/badge/Website-infinibay.net-0284c7?style=flat-square" alt="Website" /></a>
  <a href="https://github.com/Infinibay/Infinibay/releases/tag/v0.2.3"><img src="https://img.shields.io/badge/Release-v0.2.3-10b981?style=flat-square" alt="Release v0.2.3" /></a>
  <a href="https://www.infinibay.net/docs/user-guide"><img src="https://img.shields.io/badge/Docs-10--Chapter%20User%20Guide-6366f1?style=flat-square" alt="User Guide" /></a>
  <a href="https://github.com/Infinibay/Infinibay/discussions"><img src="https://img.shields.io/badge/Community-Discussions-f59e0b?style=flat-square" alt="Discussions" /></a>
  <img src="https://img.shields.io/badge/License-AGPL--3.0--or--later-334155?style=flat-square" alt="License AGPL-3.0" />
</p>

<p align="center">
  <a href="https://www.infinibay.net">
    <img src="./docs/assets/overview-studio.jpg" alt="Infinibay Harbor Studio Fleet Overview" width="100%" />
  </a>
  <br />
  <sub><em>Watch live 60 FPS demos (Blender 5.0 Native Vulkan, Godot 3D, 5-step OS Wizard &amp; Multi-GPU Pools) at <a href="https://www.infinibay.net">infinibay.net</a></em></sub>
</p>

---

## Why Infinibay?

Running Windows and Linux virtual desktops with real GPU acceleration shouldn't force teams to pay **$537/seat/month** for cloud GPU desktops or get locked into VMware/Broadcom & Citrix per-seat renewals.

- **Hyperion KVM VMM + Unattended OS Provisioning** — Create **Windows 11 Pro** (UEFI + `swtpm` TPM 2.0 + VirtIO), **Ubuntu 24.04 LTS**, and **Fedora Workstation** desktops through a 5-step wizard with live host capacity impact.
- **Helios Shared Virtual GPU (100% Pure Demantoid, Multi-Vendor)** — Share physical **NVIDIA, AMD, or Intel** GPUs concurrently across multiple VMs with out-of-the-box hardware acceleration on **Windows 11 (native Pure-Demantoid WDDM 2.0 KMD + D3D11/D3D12/OpenGL 4.6/Vulkan 1.3 UMDs)** and **Linux (Vulkan 1.3 + Mesa Zink OpenGL 4.6)** — zero per-seat vGPU licensing fees.
- **InfiniGPU Native 60 FPS Client (Pure Demantoid)** — Hardware-accelerated desktop viewer for **Windows, macOS (Universal), and Linux** supporting 1-click `infinibay://connect` links, persistent display resolution, real-time bitrate/FPS HUD, bidirectional audio/mic, USB 3.0 redirection (`usbredir`), clipboard sync, drag-and-drop uploads, 9p shared folders, and Zero-PII 6-layer self-diagnostics (`L5-GPU-01`).
- **Harbor Studio Admin + 1-Click `/workspace`** — Separate operator console and dead-simple employee portal, declarative **Blueprints** (visual form + `</> YAML`), **Golden Images**, **Desktop Pools**, and **Smart Auto-Sleep** with wake-on-connect.
- **Zero-Trust Departments & Security** — Per-department isolated subnets, `nftables` firewalling, website/domain & IP blocking, WireGuard VPN, RBAC + **LDAP / Active Directory** sync, snapshots/backups, and hash-verified audit logs (`/events`).
- **Self-Hosted & Multi-Node HA** — Single-command Docker Compose deployment (`./infinibay-init.sh --prod --gpu`), automatic HTTPS via Caddy, white-label **Theme Studio**, and multi-node high availability.

---

## Download Infinibay Client (`v0.2.3`)

Connect to any Infinibay desktop at 60 FPS via 1-click `infinibay://connect` links from `/workspace`:

| Platform | Package | Direct Download |
| :--- | :--- | :--- |
| **Windows (x64)** | Inno Setup Installer (registers `infinibay://`) | [Infinibay-Client-win-x64.exe](https://www.infinibay.net/downloads/client/latest/Infinibay-Client-win-x64.exe) · [Portable .zip](https://www.infinibay.net/downloads/client/latest/Infinibay-Client-win-x64-portable.zip) |
| **macOS (Apple Silicon + Intel)** | Universal `.dmg` (`arm64` + `x86_64`) | [Infinibay-Client-macos-universal.dmg](https://www.infinibay.net/downloads/client/latest/Infinibay-Client-macos-universal.dmg) |
| **Linux (x86_64)** | Portable `.AppImage` & Debian/Ubuntu `.deb` | [Infinibay-Client-linux-x86_64.AppImage](https://www.infinibay.net/downloads/client/latest/Infinibay-Client-linux-x86_64.AppImage) · [Ubuntu/Debian .deb](https://www.infinibay.net/downloads/client/latest/infinibay-client-linux-amd64.deb) |
| **Verification** | SHA-256 Checksums | [SHA256SUMS.txt](https://www.infinibay.net/downloads/client/latest/SHA256SUMS.txt) · [GitHub Releases](https://github.com/Infinibay/Infinibay/releases/tag/v0.2.3) |

---

## 5-Minute Server Quick Start

**Host prerequisites:** x86_64 Linux (Debian 12+, Ubuntu 22.04/24.04, Fedora 40+, Arch/CachyOS), hardware virtualization (`/dev/kvm`), Docker Engine + Compose v2, and optional NVIDIA / AMD / Intel GPU.

### Option 1: Self-Contained Release Tarball (Recommended)

Zero Rust or Demantoid compilers required on the host — includes prebuilt Hyperion VMM, guest agent binaries, and Helios GPU bundles:

```bash
curl -LO https://github.com/Infinibay/Infinibay/releases/download/v0.2.3/infinibay-v0.2.3-linux-x86_64.tar.gz
curl -LO https://github.com/Infinibay/Infinibay/releases/download/v0.2.3/infinibay-v0.2.3-linux-x86_64.tar.gz.sha256
sha256sum -c infinibay-v0.2.3-linux-x86_64.tar.gz.sha256
tar -xzf infinibay-v0.2.3-linux-x86_64.tar.gz
cd infinibay-v0.2.3
./infinibay-init.sh --prod --gpu
```

### Option 2: Clone & Fetch Pinned Component Tags (`release-manifest.json`)

```bash
git clone https://github.com/Infinibay/Infinibay.git
cd Infinibay
git checkout v0.2.3
./scripts/release.sh fetch
./scripts/release.sh check
./infinibay-init.sh --prod --gpu
```

### Option 3: AI-Assisted Installation

Using **Antigravity**, **Claude Code**, **Cursor**, or **Gemini CLI**? Paste [`docs/AI_INSTALL_PROMPT.md`](./docs/AI_INSTALL_PROMPT.md) (EN / ES) and let your coding agent check `/dev/kvm` and GPU prerequisites, configure `.env`, start the stack, and verify health endpoints automatically.

### Development Mode

```bash
./infinibay-init.sh --dev --gpu
./dev.sh status          # Show container status
./dev.sh logs            # Follow live logs
./dev.sh restart backend # Restart a single service
./dev.sh stop            # Stop stack (preserves DB and volumes)
```

---

## Inside Harbor Studio

<table>
  <tr>
    <td width="33%">
      <img src="./docs/assets/wizard-os.jpg" alt="5-Step Unattended Desktop Wizard" /><br />
      <sub><strong>5-Step Unattended Wizard</strong> — Windows 11, Ubuntu &amp; Fedora with TPM 2.0 &amp; live capacity impact</sub>
    </td>
    <td width="33%">
      <img src="./docs/assets/infrastructure-gpu.jpg" alt="Helios Shared Multi-GPU Pools" /><br />
      <sub><strong>Helios GPU Pools</strong> — Share NVIDIA, AMD &amp; Intel GPUs across concurrent VMs</sub>
    </td>
    <td width="33%">
      <img src="./docs/assets/departments-firewall.jpg" alt="Zero-Trust Departments & Firewall" /><br />
      <sub><strong>Departments &amp; Firewall</strong> — Isolated subnets, web/IP blocking, WireGuard VPN &amp; Auto-Sleep</sub>
    </td>
  </tr>
</table>

---

## Access URLs

| Service | Default URL |
| :--- | :--- |
| **Unified Web Portal (Caddy)** | `http://localhost:8080` |
| **Initial Setup Wizard** | `http://localhost:8080/setup` |
| **Employee Workspace Portal** | `http://localhost:8080/workspace` |
| **GraphQL API** | `http://localhost:4000/graphql` |
| **InfiniGPU Host Health** *(with `--gpu`)* | `http://127.0.0.1:9444/health` |
| **Helios vGPU Health** *(with `--gpu`)* | `http://127.0.0.1:9454/v1/health` |

---

## Documentation

- **[Complete 10-Chapter User Guide](https://www.infinibay.net/docs/user-guide)** — Step-by-step guides & video walkthroughs covering `/setup`, desktops, `/workspace`, Blueprints (UI & YAML), Pools & Auto-Sleep, Apps & Remote Commands, Departments & Website/IP Blocking, Users/LDAP, Snapshots & Health, and GPU/HA/Theme Studio
- **[5-Minute Installation Guide](https://www.infinibay.net/docs/getting-started/installation)** & **[Quickstart](https://www.infinibay.net/docs/getting-started/quickstart)**
- **[AI Install Prompt](./docs/AI_INSTALL_PROMPT.md)** — Guided setup prompt for AI coding agents (EN / ES)
- **[IT Administrator Guide](./docs/ADMIN_GUIDE.md)** & **[Upgrade & Recovery](./docs/UPGRADE_AND_RECOVERY.md)**

---

## Architecture & Component Repositories (`v0.2.3`)

Infinibay coordinates 7 open component repositories through [`release-manifest.json`](./release-manifest.json) and [`scripts/release.sh`](./scripts/release.sh):

| Repository | Role | `v0.2.3` Tag |
| :--- | :--- | :--- |
| [`Infinibay/Infinibay`](https://github.com/Infinibay/Infinibay) | Unified deployment (`infinibay-init.sh`), Docker Compose, HA & release manifest | `v0.2.3` |
| [`Infinibay/hyperion`](https://github.com/Infinibay/hyperion) | Pure-Demantoid KVM Virtual Machine Monitor (VMM) with PCI `4859:0201` + GOP ROM + xHCI | `v0.2.3` |
| [`Infinibay/helios`](https://github.com/Infinibay/helios) | Pure-Demantoid shared vGPU (Windows WDDM 2.0 KMD/UMDs + Linux Vulkan 1.3/Zink + CUDA) | `v0.2.3` |
| [`Infinibay/infinigpu`](https://github.com/Infinibay/infinigpu) | Pure-Demantoid 60 FPS GPU streamer (`infinigpu-host`) & native client (`infinigpu-client`) | `v0.2.3` |
| [`Infinibay/frontend`](https://github.com/Infinibay/frontend) | Harbor Studio operator UI & `/workspace` employee portal (Next.js) | `v0.19.2` |
| [`Infinibay/backend`](https://github.com/Infinibay/backend) | GraphQL API, Prisma/PostgreSQL 17, unattended OS wizards & Zero-PII diagnostics | `v0.28.2` |
| [`Infinibay/core`](https://github.com/Infinibay/core) | Virtualization & networking orchestration engine (`@infinibay/core`) | `v0.8.2` |
| [`Infinibay/agent`](https://github.com/Infinibay/agent) | Lightweight Rust guest agent (`infiniservice`) over HyperBus | `v0.4.6` |

---

## License

Infinibay is dual-licensed:
- **Open Source:** [GNU AGPL-3.0-or-later](./LICENSE) — free forever with unlimited desktops, seats, GPUs, and hosts.
- **Commercial / OEM / White-Label:** Need proprietary non-AGPL rights, assisted rollout, or MSP/OEM redistribution? Visit [infinibay.net/pricing](https://www.infinibay.net/pricing) or reach out via [GitHub Discussions](https://github.com/Infinibay/Infinibay/discussions).
