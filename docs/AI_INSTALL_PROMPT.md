# AI-Assisted Infinibay Installation Prompt

Want an AI coding assistant (**Antigravity**, **Claude Code**, **Cursor**, **Gemini CLI**, **Codex**, etc.) to inspect your machine, install missing dependencies with your approval, configure secrets and the initial Super Admin account, launch Infinibay, and verify everything end-to-end?

Open the extracted Infinibay folder in your AI assistant and **copy-paste one of the prompts below** (English or Spanish).

> ¿Prefieres instalar Infinibay con ayuda de un asistente de IA? Abre la carpeta extraída de Infinibay en tu asistente y **copia y pega el prompt en español** más abajo.

---

## English Prompt (Copy & Paste)

```markdown
You are helping me install and start **Infinibay** in this directory (`docker-compose.yml`, `docker-compose.dev.yml`, `docker-compose.gpu.yml`, `scripts/generate-gpu-overlay.sh`, and `./infinibay-init.sh`).

Follow these steps in order — do NOT install system packages or make destructive changes without asking for my confirmation first:

1. **Inspect my host environment** (read-only checks first):
   - OS / Linux distribution and package manager (`apt-get`, `dnf`, or `pacman`)
   - CPU virtualization & KVM (`/dev/kvm`, `/dev/net/tun`, and whether my user is in the `kvm` and `docker` groups)
   - GPU hardware (`nvidia-smi` for NVIDIA, or `/dev/dri/renderD*` for AMD/Intel — Infinibay supports NVIDIA, AMD, and Intel GPUs)
   - Kernel modules relevant to VMs/networking/GPU (`br_netfilter`, `vhost_net`, `vhost_vsock`, `udmabuf`)
   - Installed tools: `docker`, `docker compose` (v2), `curl`, `openssl`
   - Note: `cargo`/`rustc` and `libusb` are NOT required on the host to run the server stack (`infinigpu-host` and `helios-host` run inside Docker containers).
   - Summarize what is already ready and what is missing.

2. **Ask me two quick setup questions** before running the installer:
   - **Mode:** Do I want **Production** (`--prod`, optimized built containers) or **Development** (`--dev`, live hot-reload with `nodemon` + Next.js HMR)?
   - **GPU Acceleration (InfiniGPU + Helios + Hyperion):** If a GPU is present, do I want to enable `--gpu`? (Auto-enabled by default on GPU hosts; works automatically on NVIDIA with 1+ GPUs, AMD Radeon, and Intel via `scripts/generate-gpu-overlay.sh`.)
   - Note: Do NOT ask me for an admin email or password in the CLI — the Super Admin account is created directly in the browser `/setup` wizard after startup.

3. **Install any missing prerequisites cleanly:**
   - For each missing dependency (Docker, Docker Compose v2, `curl`, `openssl`, `docker`/`kvm` group membership, or missing kernel modules like `br_netfilter` / `vhost_vsock`), show me the exact command for my distro and ask my permission before running it.

4. **Launch the installer (`./infinibay-init.sh`):**
   - Run `./infinibay-init.sh --prod` or `./infinibay-init.sh --dev` (adding `--gpu` if enabled, or `--no-gpu` to force CPU-only).
   - What `./infinibay-init.sh` automatically handles for me:
     - Generates `.env` (`chmod 600`) with strong random secrets (`DB_PASSWORD`, `TOKENKEY`, `IDENTITY_SECRET_KEY`, `INFINIBAY_AGENT_HMAC_SECRET`), sets `INFINIBAY_HYPERVISOR=hyperion` + `TRUST_PROXY=1`, adds the LAN IP to `ALLOWED_ORIGINS`, and persists `COMPOSE_FILE` so plain `docker compose ps/logs/down` works afterward.
     - Automatically downloads the prebuilt runtime bundle (Hyperion VMM, Linux/Windows guest agents, Helios Linux/Windows guest GPU drivers) when running from a `git clone` install (or pass `--build-from-source` to compile Demantoid, Hyperion, Agent, and Helios guest drivers locally).
     - Detects host port conflicts (for example if port `8080` is already in use, it automatically picks a free port like `8081`).
     - When `--gpu` is enabled, runs `./scripts/generate-gpu-overlay.sh` to create `docker-compose.gpu.local.yml` matching my exact host GPU (NVIDIA libs & `/dev/nvidia*` devices, or Mesa/VA-API over `/dev/dri` for AMD/Intel) and starts both `infinigpu-host` and `helios-host` containers automatically.
     - Runs Prisma migrations, seeds RBAC roles + `Default` department + `/setup` onboarding state (with 0 users so I create the Super Admin in the browser), runs `production-preflight`, and pre-downloads `virtio-win.iso` for Windows VMs.
   - Do NOT run the legacy `./infinigpu/scripts/infinigpu-host.sh` host daemon — `infinigpu-host` and `helios-host` are already managed by Docker Compose.

5. **Verify health endpoints & guide me through first-run setup:**
   - Check container status (`docker compose ps`) and verify:
     - Unified Web Portal (Caddy): `http://localhost:<PROXY_HTTP_PORT>` (default `8080`, or whatever port `./infinibay-init.sh` selected)
     - Direct Frontend: `http://localhost:<FRONTEND_PORT>` (default `3000`)
     - GraphQL API: `http://localhost:<PROXY_HTTP_PORT>/graphql`
     - InfiniGPU Host (if `--gpu`): `http://127.0.0.1:9444/health`
     - Helios GPU Host (if `--gpu`): `http://127.0.0.1:9454/v1/health`
   - Give me clear next steps to open `/setup` in the browser, create my Super Admin account directly in the onboarding wizard, and download/upload my first OS ISO (noting that `virtio-win.iso`, Infinibay guest agents, Hyperion VMM, and Helios guest drivers are already staged automatically).
   - If I also want to run the native Linux **Infinibay Client** desktop viewer on this same workstation with USB redirection, offer to run `./infinigpu/scripts/install-usb-udev-rules.sh` and `./infinigpu/scripts/install-uri-handler.sh`.
```

---

## Prompt en Español (Copiar y Pegar)

```markdown
Ayúdame a instalar y levantar **Infinibay** en esta carpeta (`docker-compose.yml`, `docker-compose.dev.yml`, `docker-compose.gpu.yml`, `scripts/generate-gpu-overlay.sh` y `./infinibay-init.sh`).

Sigue estos pasos en orden — NO instales paquetes del sistema ni hagas cambios destructivos sin pedirme confirmación antes:

1. **Inspecciona mi entorno local** (solo lectura primero):
   - Sistema operativo / distribución Linux y gestor de paquetes (`apt-get`, `dnf` o `pacman`)
   - Virtualización CPU y KVM (`/dev/kvm`, `/dev/net/tun`, y si mi usuario pertenece a los grupos `kvm` y `docker`)
   - Hardware GPU (`nvidia-smi` para NVIDIA, o `/dev/dri/renderD*` para AMD/Intel — Infinibay soporta GPUs NVIDIA, AMD e Intel)
   - Módulos del kernel para VMs/red/GPU (`br_netfilter`, `vhost_net`, `vhost_vsock`, `udmabuf`)
   - Herramientas instaladas: `docker`, `docker compose` (v2), `curl`, `openssl`
   - Nota: NO hace falta instalar `cargo`/`rustc` ni `libusb` en el host para correr el servidor (`infinigpu-host` y `helios-host` corren dentro de contenedores Docker).
   - Muéstrame un resumen claro de qué está listo y qué falta.

2. **Pregúntame dos cosas rápidas antes de ejecutar el instalador:**
   - **Modo:** ¿Quiero **Producción** (`--prod`, contenedores compilados y optimizados) o **Desarrollo** (`--dev`, hot-reload en vivo con `nodemon` + Next.js HMR)?
   - **Aceleración GPU (InfiniGPU + Helios + Hyperion):** Si hay GPU disponible, ¿quiero habilitar `--gpu`? (Se habilita automáticamente si hay GPU; funciona en NVIDIA con 1 o más GPUs, AMD Radeon e Intel mediante `scripts/generate-gpu-overlay.sh`.)
   - Nota: NO me pidas email ni contraseña de administrador por la línea de comandos — la cuenta Super Admin se crea directamente en el asistente web `/setup` al terminar.

3. **Instala los prerrequisitos faltantes de forma limpia:**
   - Por cada dependencia faltante (Docker, Docker Compose v2, `curl`, `openssl`, grupos `docker`/`kvm` o módulos como `br_netfilter` / `vhost_vsock`), muéstrame el comando exacto para mi distro y pídeme permiso antes de ejecutarlo.

4. **Ejecuta el instalador (`./infinibay-init.sh`):**
   - Corre `./infinibay-init.sh --prod` o `./infinibay-init.sh --dev` (añadiendo `--gpu` si lo habilité, o `--no-gpu` para forzar solo CPU).
   - Qué hace automáticamente `./infinibay-init.sh`:
     - Genera `.env` (`chmod 600`) con secretos aleatorios seguros (`DB_PASSWORD`, `TOKENKEY`, `IDENTITY_SECRET_KEY`, `INFINIBAY_AGENT_HMAC_SECRET`), fija `INFINIBAY_HYPERVISOR=hyperion` y `TRUST_PROXY=1`, agrega la IP LAN a `ALLOWED_ORIGINS` y guarda `COMPOSE_FILE` para que `docker compose ps/logs/down` funcionen directamente.
     - Descarga automáticamente el paquete precompilado (Hyperion VMM, agentes Linux/Windows y drivers GPU Helios Linux/Windows) en instalaciones por `git clone` (o usa `--build-from-source` para compilar Demantoid, Hyperion, Agent y Helios guest desde código fuente).
     - Detecta puertos ocupados en el host (por ejemplo, si el puerto `8080` está ocupado, elige automáticamente uno libre como `8081`).
     - Con `--gpu`, ejecuta `./scripts/generate-gpu-overlay.sh` para crear `docker-compose.gpu.local.yml` adaptado a mi GPU real (librerías y nodos `/dev/nvidia*` en NVIDIA, o Mesa/VA-API sobre `/dev/dri` en AMD/Intel) y levanta automáticamente los contenedores `infinigpu-host` y `helios-host`.
     - Aplica las migraciones de Prisma, inicializa roles RBAC + departamento `Default` + estado de `/setup` (con 0 usuarios para crear el Super Admin en el navegador), corre `production-preflight` y pre-descarga `virtio-win.iso` para VMs Windows.
   - NO ejecutes el demonio legacy `./infinigpu/scripts/infinigpu-host.sh` en el host: `infinigpu-host` y `helios-host` ya corren gestionados por Docker Compose.

5. **Verifica los endpoints de salud y guíame en el primer inicio:**
   - Comprueba el estado de los contenedores (`docker compose ps`) y verifica:
     - Portal Web Unificado (Caddy): `http://localhost:<PROXY_HTTP_PORT>` (por defecto `8080`, o el puerto elegido por `./infinibay-init.sh`)
     - Frontend Directo: `http://localhost:<FRONTEND_PORT>` (por defecto `3000`)
     - GraphQL API: `http://localhost:<PROXY_HTTP_PORT>/graphql`
     - InfiniGPU Host (si se habilitó `--gpu`): `http://127.0.0.1:9444/health`
     - Helios GPU Host (si se habilitó `--gpu`): `http://127.0.0.1:9454/v1/health`
   - Indícame los pasos para abrir `/setup` en el navegador, crear mi cuenta Super Admin directamente en el asistente inicial y descargar/subir mi primera ISO (recordando que `virtio-win.iso`, Hyperion VMM, los agentes de Infinibay y los drivers Helios para invitados Linux/Windows ya vienen listos automáticamente).
   - Si además voy a usar el cliente de escritorio nativo **Infinibay Client** en esta misma máquina Linux con redirección USB, ofréceme ejecutar `./infinigpu/scripts/install-usb-udev-rules.sh` y `./infinigpu/scripts/install-uri-handler.sh`.
```
