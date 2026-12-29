#!/usr/bin/env bash
# Build Infinibay native runtime components completely from source:
#   1. Demantoid compiler (`dm`) from https://github.com/Infinibay/demantoid
#   2. Hyperion pure-KVM VMM (`hyperion/build/hyperion`)
#   3. Infinibay Guest Agent (`agent/prebuilt/binaries/linux/{infinibay-agent,hyperbus-bridge}` + scripts)
#   4. Helios Linux Guest GPU Stack (`helios/target/windows-guest-bundle/linux/helios-guest-linux.tar.gz`)
#   5. Optional: Native Desktop Client (`infinigpu-client`) via `--client`
#
# Note: Docker Compose already builds `core`, `backend`, `frontend` (+ `harbor`),
# `infinigpu-host`, and `helios-host` from source automatically. Most users do NOT
# need this script because `./scripts/release.sh fetch` and `./infinibay-init.sh`
# download the verified prebuilt runtime bundle automatically.
#
# Use this script for air-gapped/source-only builds, non-x86_64 hosts (e.g. ARM64),
# or local development of Hyperion / Agent / Helios guest drivers.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEMANTOID_REPO="${DEMANTOID_REPO:-https://github.com/Infinibay/demantoid.git}"
DEMANTOID_DIR="${DEMANTOID_DIR:-${ROOT_DIR}/.build-tools/demantoid}"

BUILD_HYPERION=false
BUILD_AGENT=false
BUILD_HELIOS_GUEST=false
BUILD_CLIENT=false
EXPLICIT_TARGETS=false

usage() {
  cat <<EOF
Usage: ./scripts/build-from-source.sh [options]

Options:
  --all           Build Hyperion (via Demantoid), Agent, and Helios Linux guest stack (default)
  --hyperion      Build Demantoid compiler (if missing) + hyperion/build/hyperion
  --agent         Build Linux guest agent + hyperbus-bridge into agent/prebuilt/
  --helios-guest  Build Helios Linux guest ICD + agent into helios/target/windows-guest-bundle/linux/
  --client        Also build native desktop viewer (infinigpu-client) locally
  -h, --help      Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --all) BUILD_HYPERION=true; BUILD_AGENT=true; BUILD_HELIOS_GUEST=true; EXPLICIT_TARGETS=true; shift ;;
    --hyperion) BUILD_HYPERION=true; EXPLICIT_TARGETS=true; shift ;;
    --agent) BUILD_AGENT=true; EXPLICIT_TARGETS=true; shift ;;
    --helios-guest) BUILD_HELIOS_GUEST=true; EXPLICIT_TARGETS=true; shift ;;
    --client) BUILD_CLIENT=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: Unknown option: $1" >&2; usage >&2; exit 1 ;;
  esac
done

if [[ "$EXPLICIT_TARGETS" != "true" ]]; then
  BUILD_HYPERION=true
  BUILD_AGENT=true
  BUILD_HELIOS_GUEST=true
fi

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "ERROR: '$1' is required to build from source. $2" >&2
    exit 1
  fi
}

require_cmd cargo "Install Rust via https://rustup.rs"
require_cmd git "Install git via your package manager."

# ── 1. Demantoid compiler + Hyperion VMM ─────────────────────────────────────
if [[ "$BUILD_HYPERION" == "true" ]]; then
  echo "==> [1/4] Building Hyperion VMM from source..."
  DM_BIN="$(command -v dm || true)"
  if [[ -z "$DM_BIN" ]]; then
    if [[ -x "${DEMANTOID_DIR}/target/release/dm" ]]; then
      DM_BIN="${DEMANTOID_DIR}/target/release/dm"
    else
      echo "  -> 'dm' not found in PATH; cloning & compiling Demantoid (${DEMANTOID_REPO})..."
      mkdir -p "$(dirname "$DEMANTOID_DIR")"
      if [[ ! -d "${DEMANTOID_DIR}/.git" ]]; then
        git clone --depth 1 "$DEMANTOID_REPO" "$DEMANTOID_DIR"
      else
        git -C "$DEMANTOID_DIR" pull --ff-only || true
      fi
      (cd "$DEMANTOID_DIR" && cargo build --release --locked -p demantoid-cli)
      DM_BIN="${DEMANTOID_DIR}/target/release/dm"
    fi
  fi
  echo "  -> Using Demantoid compiler: ${DM_BIN}"
  mkdir -p "${ROOT_DIR}/hyperion/build"
  (cd "${ROOT_DIR}/hyperion" && "$DM_BIN" build -O3 src/main.dm -o build/hyperion)
  chmod +x "${ROOT_DIR}/hyperion/build/hyperion"
  echo "  [OK] Built ${ROOT_DIR}/hyperion/build/hyperion"
fi

# ── 2. Infinibay Guest Agent (Linux + optional Windows via mingw) ────────────
if [[ "$BUILD_AGENT" == "true" ]]; then
  echo "==> [2/4] Building Infinibay Guest Agent from source..."
  mkdir -p "${ROOT_DIR}/agent/prebuilt/binaries/linux" \
           "${ROOT_DIR}/agent/prebuilt/binaries/windows" \
           "${ROOT_DIR}/agent/prebuilt/install"
  (cd "${ROOT_DIR}/agent" && cargo build --release --locked)
  cp -f "${ROOT_DIR}/agent/target/release/infiniservice" \
        "${ROOT_DIR}/agent/prebuilt/binaries/linux/infinibay-agent"
  chmod +x "${ROOT_DIR}/agent/prebuilt/binaries/linux/infinibay-agent"

  if [[ -f "${ROOT_DIR}/agent/target/release/hyperbus_bridge" ]]; then
    cp -f "${ROOT_DIR}/agent/target/release/hyperbus_bridge" \
          "${ROOT_DIR}/agent/prebuilt/binaries/linux/hyperbus-bridge"
    chmod +x "${ROOT_DIR}/agent/prebuilt/binaries/linux/hyperbus-bridge"
  else
    echo "  [WARN] hyperbus_bridge binary not found at ${ROOT_DIR}/agent/target/release/hyperbus_bridge" >&2
  fi

  if [[ -d "${ROOT_DIR}/agent/install" ]]; then
    cp -f "${ROOT_DIR}/agent/install/install-linux.sh" "${ROOT_DIR}/agent/prebuilt/install/" 2>/dev/null || true
    cp -f "${ROOT_DIR}/agent/install/install-windows.ps1" "${ROOT_DIR}/agent/prebuilt/install/" 2>/dev/null || true
    chmod +x "${ROOT_DIR}/agent/prebuilt/install/install-linux.sh" 2>/dev/null || true
  fi

  # Optional Windows cross-build if target + mingw linker are available
  if rustup target list --installed 2>/dev/null | grep -q '^x86_64-pc-windows-gnu$' \
     && command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1; then
    echo "  -> Cross-compiling Windows guest agent (x86_64-pc-windows-gnu)..."
    (cd "${ROOT_DIR}/agent" && cargo build --release --locked --target x86_64-pc-windows-gnu)
    cp -f "${ROOT_DIR}/agent/target/x86_64-pc-windows-gnu/release/infiniservice.exe" \
          "${ROOT_DIR}/agent/prebuilt/binaries/windows/infinibay-agent.exe"
  fi
  echo "  [OK] Staged agent binaries into ${ROOT_DIR}/agent/prebuilt/"
fi

# ── 3. Helios Linux Guest GPU Stack ──────────────────────────────────────────
if [[ "$BUILD_HELIOS_GUEST" == "true" ]]; then
  echo "==> [3/4] Building Helios Linux guest ICD & broker agent from source..."
  (cd "${ROOT_DIR}/helios" && cargo build --release --locked -p helios-vk-icd -p helios-guest-agent)
  LINUX_BUNDLE_DIR="${ROOT_DIR}/helios/target/windows-guest-bundle/linux"
  mkdir -p "${LINUX_BUNDLE_DIR}"
  cp -f "${ROOT_DIR}/helios/target/release/libhelios_vk_icd.so" "${LINUX_BUNDLE_DIR}/libhelios_vk_icd.so"
  cp -f "${ROOT_DIR}/helios/target/release/helios-guest-agent" "${LINUX_BUNDLE_DIR}/helios-guest-agent"
  chmod +x "${LINUX_BUNDLE_DIR}/libhelios_vk_icd.so" "${LINUX_BUNDLE_DIR}/helios-guest-agent"

  if [[ -f "${ROOT_DIR}/helios/packaging/guest/install-helios-guest.sh" ]]; then
    cp -f "${ROOT_DIR}/helios/packaging/guest/install-helios-guest.sh" "${LINUX_BUNDLE_DIR}/install-helios-guest.sh"
    chmod +x "${LINUX_BUNDLE_DIR}/install-helios-guest.sh"
  fi
  if [[ -d "${ROOT_DIR}/helios/packaging/guest/helios-shm-kmod" ]]; then
    rm -rf "${LINUX_BUNDLE_DIR}/helios-shm-kmod"
    cp -r "${ROOT_DIR}/helios/packaging/guest/helios-shm-kmod" "${LINUX_BUNDLE_DIR}/helios-shm-kmod"
  fi
  cat > "${LINUX_BUNDLE_DIR}/helios_icd.json" <<'EOF'
{
  "file_format_version": "1.0.1",
  "ICD": {
    "library_path": "/usr/lib/x86_64-linux-gnu/libhelios_vk_icd.so",
    "api_version": "1.3.296",
    "is_portability_driver": false
  }
}
EOF
  (cd "${LINUX_BUNDLE_DIR}" && tar -czf helios-guest-linux.tar.gz \
    helios-guest-agent libhelios_vk_icd.so helios_icd.json install-helios-guest.sh \
    $( [[ -d helios-shm-kmod ]] && echo helios-shm-kmod ))
  echo "  [OK] Built ${LINUX_BUNDLE_DIR}/helios-guest-linux.tar.gz"
fi

# ── 4. Optional: Native InfiniGPU Desktop Client ─────────────────────────────
if [[ "$BUILD_CLIENT" == "true" ]]; then
  echo "==> [4/4] Building native infinigpu-client desktop viewer from source..."
  (cd "${ROOT_DIR}/infinigpu" && cargo build --release --locked -p infinigpu-client)
  echo "  [OK] Built ${ROOT_DIR}/infinigpu/target/release/infinigpu-client"
fi

echo ""
echo "==> Source build complete. Run './infinibay-init.sh --prod --gpu' to start Infinibay."
