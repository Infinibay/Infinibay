#!/usr/bin/env bash
# Build Infinibay native runtime components completely from source (Demantoid-first):
#   0. Demantoid compiler (`dm`) + pure-Rust runtime (`libdemantoid_rt.a`) — always built first
#   1. Hyperion pure-KVM VMM (`hyperion/build/hyperion`) via `dm build -O3`
#   2. Infinibay Guest Agent (`agent/prebuilt/binaries/linux/{infinibay-agent,hyperbus-bridge}` + scripts)
#   3. Helios Linux Guest GPU Stack (`helios/target/windows-guest-bundle/linux/helios-guest-linux.tar.gz`)
#      using pure-Demantoid `helios-guest-agent`, `helios-ctl`, and `libhelios_vk_icd.so`
#   4. InfiniGPU Headless Diagnostic Binary (`infinigpu/prebuilt/infinigpu-diag`) via `dm build --verified -O3`
#   5. Optional: Shared Demantoid Docker toolchain image (`infinibay-dm-toolchain:local`) via `--dm-toolchain`
#   6. Optional: Native Desktop Client (`infinigpu-client` with verified `dm/infinigpu-client-core`) via `--client`
#
# Note: Docker Compose already builds `core`, `backend`, `frontend` (+ `harbor`),
# `infinigpu-host` (Demantoid), and `helios-host` (Demantoid) from source automatically
# using `infinibay-dm-toolchain:local`. Most users do NOT need this script because
# `./scripts/release.sh fetch` and `./infinibay-init.sh` download the verified prebuilt
# runtime bundle automatically.
#
# Use this script for air-gapped/source-only builds, non-x86_64 hosts (e.g. ARM64),
# or local development of Demantoid / Hyperion / Agent / Helios guest drivers.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEMANTOID_REPO="${DEMANTOID_REPO:-https://github.com/Infinibay/demantoid.git}"
DEMANTOID_REF="${DEMANTOID_REF:-main}"
DEMANTOID_DIR="${DEMANTOID_DIR:-${ROOT_DIR}/.build-tools/demantoid}"

BUILD_HYPERION=false
BUILD_AGENT=false
BUILD_HELIOS_GUEST=false
BUILD_HELIOS_WINDOWS_GUEST="auto"
BUILD_INFINIGPU_DIAG=false
BUILD_DM_TOOLCHAIN=false
BUILD_CLIENT=false
EXPLICIT_TARGETS=false

usage() {
  cat <<EOF
Usage: ./scripts/build-from-source.sh [options]

Options:
  --all                    Build Demantoid, Hyperion, Agent, Helios guest stacks (Linux + Windows when mingw64 installed), and infinigpu-diag (default)
  --dm-toolchain           Build shared Docker toolchain image (infinibay-dm-toolchain:local)
  --hyperion               Build Demantoid compiler (if missing) + hyperion/build/hyperion
  --agent                  Build Linux guest agent + hyperbus-bridge into agent/prebuilt/
  --helios-guest           Build Helios Linux guest stack (helios-guest-agent, helios-ctl, ICD) via Demantoid
  --helios-windows-guest   Cross-compile Helios Windows guest bundle (ICD + drivers + optional WDDM 2.x) via mingw64
  --infinigpu-diag         Build pure-Demantoid headless diagnostic probe (infinigpu/prebuilt/infinigpu-diag)
  --client                 Also build native desktop viewer (infinigpu-client + verified dm_core) locally
  -h, --help               Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --all) BUILD_HYPERION=true; BUILD_AGENT=true; BUILD_HELIOS_GUEST=true; BUILD_HELIOS_WINDOWS_GUEST="auto"; BUILD_INFINIGPU_DIAG=true; EXPLICIT_TARGETS=true; shift ;;
    --dm-toolchain) BUILD_DM_TOOLCHAIN=true; EXPLICIT_TARGETS=true; shift ;;
    --hyperion) BUILD_HYPERION=true; EXPLICIT_TARGETS=true; shift ;;
    --agent) BUILD_AGENT=true; EXPLICIT_TARGETS=true; shift ;;
    --helios-guest) BUILD_HELIOS_GUEST=true; EXPLICIT_TARGETS=true; shift ;;
    --helios-windows-guest) BUILD_HELIOS_WINDOWS_GUEST="true"; EXPLICIT_TARGETS=true; shift ;;
    --infinigpu-diag) BUILD_INFINIGPU_DIAG=true; EXPLICIT_TARGETS=true; shift ;;
    --client) BUILD_CLIENT=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: Unknown option: $1" >&2; usage >&2; exit 1 ;;
  esac
done

if [[ "$EXPLICIT_TARGETS" != "true" ]]; then
  BUILD_HYPERION=true
  BUILD_AGENT=true
  BUILD_HELIOS_GUEST=true
  BUILD_HELIOS_WINDOWS_GUEST="auto"
  BUILD_INFINIGPU_DIAG=true
elif [[ "$BUILD_HELIOS_WINDOWS_GUEST" == "auto" && "$BUILD_HELIOS_GUEST" != "true" ]]; then
  BUILD_HELIOS_WINDOWS_GUEST="false"
fi

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "ERROR: '$1' is required to build from source. $2" >&2
    exit 1
  fi
}

require_cmd git "Install git via your package manager."

# ── 0. Demantoid Compiler (`dm`) + Pure-Rust Runtime (always Step 0) ─────────
ensure_dm_compiler() {
  echo "==> [0/5] Ensuring Demantoid compiler (dm) + pure-Rust runtime..."

  local dm_src_dir=""
  for candidate in \
    "${DEMANTOID_DIR}" \
    "${ROOT_DIR}/../Demantoid" \
    "${ROOT_DIR}/../demantoid"; do
    if [[ -n "$candidate" && -f "${candidate}/Cargo.toml" && -d "${candidate}/crates" && -d "${candidate}/std" ]]; then
      dm_src_dir="$(cd "$candidate" && pwd)"
      break
    fi
  done

  if [[ -n "${DM_BIN:-}" && -x "${DM_BIN}" ]]; then
    :
  elif [[ -n "$dm_src_dir" && -x "${dm_src_dir}/target/release/dm" ]]; then
    DM_BIN="${dm_src_dir}/target/release/dm"
  elif command -v dm >/dev/null 2>&1; then
    DM_BIN="$(command -v dm)"
  else
    if [[ -z "$dm_src_dir" ]]; then
      echo "  -> 'dm' not found; cloning Demantoid (${DEMANTOID_REPO} @ ${DEMANTOID_REF}) into ${DEMANTOID_DIR}..."
      mkdir -p "$(dirname "$DEMANTOID_DIR")"
      if [[ ! -d "${DEMANTOID_DIR}/.git" ]]; then
        git clone --depth 1 --branch "$DEMANTOID_REF" "$DEMANTOID_REPO" "$DEMANTOID_DIR"
      else
        git -C "$DEMANTOID_DIR" pull --ff-only || true
      fi
      dm_src_dir="$DEMANTOID_DIR"
    else
      echo "  -> Compiling Demantoid from local checkout (${dm_src_dir})..."
    fi
    require_cmd cargo "Install Rust via https://rustup.rs"
    (cd "$dm_src_dir" && cargo build --release --locked -p demantoid-cli \
      && RUSTFLAGS="-C relocation-model=pic" cargo build --release --locked -p demantoid-rt -p demantoid-rt-core)
    DM_BIN="${dm_src_dir}/target/release/dm"
  fi

  # Ensure libdemantoid_rt.a exists if we have a source tree
  if [[ -n "$dm_src_dir" && ! -f "${dm_src_dir}/target/release/libdemantoid_rt.a" ]]; then
    require_cmd cargo "Install Rust via https://rustup.rs"
    (cd "$dm_src_dir" && RUSTFLAGS="-C relocation-model=pic" cargo build --release --locked -p demantoid-rt -p demantoid-rt-core)
  fi

  export DM_BIN
  if [[ -n "$dm_src_dir" ]]; then
    export DM_STD_ROOT="${DM_STD_ROOT:-${dm_src_dir}/std}"
    if [[ -f "${dm_src_dir}/target/release/libdemantoid_rt.a" ]]; then
      export DM_RT_LIB="${DM_RT_LIB:-${dm_src_dir}/target/release/libdemantoid_rt.a}"
    fi
  fi
  echo "  [OK] Using Demantoid compiler: ${DM_BIN} ($("${DM_BIN}" --version 2>/dev/null | head -n1 || echo 'dm'))"
}

ensure_dm_compiler

# ── Optional: Shared Demantoid Docker Toolchain Image ────────────────────────
if [[ "$BUILD_DM_TOOLCHAIN" == "true" ]]; then
  echo "==> Building shared Demantoid Docker toolchain image..."
  "${ROOT_DIR}/scripts/build-dm-toolchain.sh"
fi

# ── 1. Hyperion VMM (Demantoid) ──────────────────────────────────────────────
if [[ "$BUILD_HYPERION" == "true" ]]; then
  echo "==> [1/5] Building Hyperion VMM from source (Demantoid)..."
  mkdir -p "${ROOT_DIR}/hyperion/build"
  (cd "${ROOT_DIR}/hyperion" && "$DM_BIN" build -O3 src/main.dm -o build/hyperion)
  chmod +x "${ROOT_DIR}/hyperion/build/hyperion"
  echo "  [OK] Built ${ROOT_DIR}/hyperion/build/hyperion"
fi

# ── 2. Infinibay Guest Agent (Linux + optional Windows via mingw) ────────────
if [[ "$BUILD_AGENT" == "true" ]]; then
  echo "==> [2/5] Building Infinibay Guest Agent from source..."
  require_cmd cargo "Install Rust via https://rustup.rs"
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
    (cd "${ROOT_DIR}/agent" && cargo build --release --locked --target x86_64-pc-windows-gnu --bin infiniservice)
    cp -f "${ROOT_DIR}/agent/target/x86_64-pc-windows-gnu/release/infiniservice.exe" \
          "${ROOT_DIR}/agent/prebuilt/binaries/windows/infinibay-agent.exe"
  fi
  echo "  [OK] Staged agent binaries into ${ROOT_DIR}/agent/prebuilt/"
fi

# ── 3. Helios Linux Guest GPU Stack (Demantoid-first) ────────────────────────
if [[ "$BUILD_HELIOS_GUEST" == "true" ]]; then
  echo "==> [3/5] Building Helios Linux guest stack from source (Demantoid)..."
  LINUX_BUNDLE_DIR="${ROOT_DIR}/helios/target/windows-guest-bundle/linux"
  mkdir -p "${LINUX_BUNDLE_DIR}"

  # 3a. Pure-Demantoid helios-guest-agent (verified -O3)
  (cd "${ROOT_DIR}/helios/dm/helios-guest-agent" \
    && "$DM_BIN" verify --check-lock specs.lock src/main.dm \
    && "$DM_BIN" build --verified -O3 -o "${LINUX_BUNDLE_DIR}/helios-guest-agent" src/main.dm)
  chmod +x "${LINUX_BUNDLE_DIR}/helios-guest-agent"
  echo "  [OK] Built pure-Demantoid ${LINUX_BUNDLE_DIR}/helios-guest-agent"

  # 3b. Pure-Demantoid helios-ctl (verified -O3)
  if [[ -f "${ROOT_DIR}/helios/dm/helios-ctl/src/main.dm" ]]; then
    (cd "${ROOT_DIR}/helios/dm/helios-ctl" \
      && "$DM_BIN" verify --check-lock specs.lock src/main.dm \
      && "$DM_BIN" build --verified -O3 -o "${LINUX_BUNDLE_DIR}/helios-ctl" src/main.dm)
    chmod +x "${LINUX_BUNDLE_DIR}/helios-ctl"
    echo "  [OK] Built pure-Demantoid ${LINUX_BUNDLE_DIR}/helios-ctl"
  fi

  # 3c. Pure-Demantoid Vulkan & CUDA ICD shared libraries (0 Cargo)
  (cd "${ROOT_DIR}/helios/dm/helios-vk-icd" \
    && "$DM_BIN" verify --check-lock specs.lock src/main.dm \
    && "$DM_BIN" build --shared --verified -O3 -o "${LINUX_BUNDLE_DIR}/libhelios_vk_icd.so" src/cdylib_vk.dm)
  chmod +x "${LINUX_BUNDLE_DIR}/libhelios_vk_icd.so"
  echo "  [OK] Built pure-Demantoid ${LINUX_BUNDLE_DIR}/libhelios_vk_icd.so"

  if [[ -f "${ROOT_DIR}/helios/dm/helios-cuda-icd/src/cdylib_cuda.dm" ]]; then
    (cd "${ROOT_DIR}/helios/dm/helios-cuda-icd" \
      && "$DM_BIN" verify --check-lock specs.lock src/main.dm \
      && "$DM_BIN" build --shared --verified -O3 -o "${LINUX_BUNDLE_DIR}/libhelios_cuda_icd.so" src/cdylib_cuda.dm)
    chmod +x "${LINUX_BUNDLE_DIR}/libhelios_cuda_icd.so"
    echo "  [OK] Built pure-Demantoid ${LINUX_BUNDLE_DIR}/libhelios_cuda_icd.so"
  fi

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
  TAR_ITEMS=(helios-guest-agent libhelios_vk_icd.so helios_icd.json install-helios-guest.sh)
  [[ -f "${LINUX_BUNDLE_DIR}/helios-ctl" ]] && TAR_ITEMS+=(helios-ctl)
  [[ -f "${LINUX_BUNDLE_DIR}/libhelios_cuda_icd.so" ]] && TAR_ITEMS+=(libhelios_cuda_icd.so)
  [[ -d "${LINUX_BUNDLE_DIR}/helios-shm-kmod" ]] && TAR_ITEMS+=(helios-shm-kmod)
  (cd "${LINUX_BUNDLE_DIR}" && tar -czf helios-guest-linux.tar.gz "${TAR_ITEMS[@]}")
  echo "  [OK] Built ${LINUX_BUNDLE_DIR}/helios-guest-linux.tar.gz"
fi

# ── 3d. Helios Windows Guest Bundle (auto in --all when mingw64 installed) ───
if [[ "$BUILD_HELIOS_WINDOWS_GUEST" == "true" ]] || { [[ "$BUILD_HELIOS_WINDOWS_GUEST" == "auto" && -x "${ROOT_DIR}/helios/packaging/guest/build-windows-bundle.sh" ]] && command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1; }; then
  if [[ "$BUILD_HELIOS_WINDOWS_GUEST" == "true" ]]; then
    require_cmd x86_64-w64-mingw32-gcc "Install mingw-w64 (x86_64-w64-mingw32-gcc) to cross-compile the Windows guest bundle."
  fi
  echo "==> [3d/5] Building Helios Windows guest bundle (Demantoid + mingw64)..."
  "${ROOT_DIR}/helios/packaging/guest/build-windows-bundle.sh" \
    --dm "${DM_BIN}" \
    --out "${ROOT_DIR}/helios/target/windows-guest-bundle"
  echo "  [OK] Staged Windows guest bundle in ${ROOT_DIR}/helios/target/windows-guest-bundle"
fi

# ── 4. InfiniGPU Headless Diagnostic Binary (pure Demantoid) ─────────────────
if [[ "$BUILD_INFINIGPU_DIAG" == "true" ]]; then
  echo "==> [4/5] Building InfiniGPU headless diagnostic binary (Demantoid)..."
  mkdir -p "${ROOT_DIR}/infinigpu/prebuilt"
  (cd "${ROOT_DIR}/infinigpu/dm/infinigpu-client-core" \
    && "$DM_BIN" verify --check-lock specs.lock src/main.dm \
    && "$DM_BIN" build --verified -O3 -o "${ROOT_DIR}/infinigpu/prebuilt/infinigpu-diag" src/main.dm)
  chmod +x "${ROOT_DIR}/infinigpu/prebuilt/infinigpu-diag"
  "${ROOT_DIR}/infinigpu/prebuilt/infinigpu-diag" --self-test
  echo "  [OK] Built & self-tested ${ROOT_DIR}/infinigpu/prebuilt/infinigpu-diag"
fi

# ── 5. Optional: Native InfiniGPU Desktop Client (links verified dm_core) ────
if [[ "$BUILD_CLIENT" == "true" ]]; then
  echo "==> [5/5] Building native infinigpu-client desktop viewer (DM_BIN=${DM_BIN})..."
  require_cmd cargo "Install Rust via https://rustup.rs"
  (cd "${ROOT_DIR}/infinigpu" && cargo build --release --locked -p infinigpu-client)
  echo "  [OK] Built ${ROOT_DIR}/infinigpu/target/release/infinigpu-client"
fi

echo ""
echo "==> Source build complete. Run './infinibay-init.sh --prod --gpu' to start Infinibay."
