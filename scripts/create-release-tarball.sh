#!/usr/bin/env bash
# Builds a clean, self-contained, distributable source tarball of Infinibay
# WITHOUT .git directories, node_modules, build caches, or local secrets.
# Includes prebuilt runtime assets that recipients don't have compilers for
# (Hyperion VMM binary, Helios Windows/Linux guest bundles, Infinibay Agent binaries).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RELEASE_VERSION=""
OUT_PATH=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      RELEASE_VERSION="${2#v}"
      shift 2
      ;;
    -h|--help)
      echo "Usage: $0 [--version <X.Y.Z>] [output-path.tar.gz]"
      exit 0
      ;;
    *)
      OUT_PATH="$1"
      shift
      ;;
  esac
done

if [[ -z "$RELEASE_VERSION" && -f "${ROOT_DIR}/VERSION" ]]; then
  RELEASE_VERSION="$(tr -d '[:space:]' < "${ROOT_DIR}/VERSION")"
fi

if [[ -n "$RELEASE_VERSION" ]]; then
  PKG_DIR_NAME="infinibay-v${RELEASE_VERSION}"
  DEFAULT_TARBALL="infinibay-v${RELEASE_VERSION}-linux-x86_64.tar.gz"
else
  STAMP="$(date +%Y%m%d)"
  PKG_DIR_NAME="infinibay-${STAMP}"
  DEFAULT_TARBALL="${PKG_DIR_NAME}.tar.gz"
fi

OUT_PATH="${OUT_PATH:-${ROOT_DIR}/${DEFAULT_TARBALL}}"

STAGE_BASE="$(mktemp -d)"
STAGE_DIR="${STAGE_BASE}/${PKG_DIR_NAME}"
trap 'rm -rf "$STAGE_BASE"' EXIT

mkdir -p "$STAGE_DIR"

echo "==> Staging clean Infinibay package (${PKG_DIR_NAME}) in ${STAGE_DIR}..."

# 1. Top-level scripts, compose files, release metadata, configs, and docs
for f in \
  VERSION \
  release-manifest.json \
  LICENSE \
  infinibay-init.sh \
  dev.sh \
  infinibay-cluster.sh \
  infinibay-support-bundle.sh \
  Caddyfile \
  Dockerfile.dm-toolchain \
  README.md \
  .env.example \
  .dockerignore \
  docker-compose.yml \
  docker-compose.dev.yml \
  docker-compose.gpu.yml \
  docker-compose.ha.yml \
  docker-compose.compute.yml; do
  [[ -e "${ROOT_DIR}/${f}" ]] && cp -a "${ROOT_DIR}/${f}" "${STAGE_DIR}/"
done

mkdir -p "${STAGE_DIR}/scripts"
for sf in \
  generate-gpu-overlay.sh \
  release.sh \
  build-from-source.sh \
  build-dm-toolchain.sh \
  diag-verify \
  infinibay-guest-diag.sh \
  infinibay-guest-diag.ps1; do
  [[ -e "${ROOT_DIR}/scripts/${sf}" ]] && cp -a "${ROOT_DIR}/scripts/${sf}" "${STAGE_DIR}/scripts/"
done

if [[ -d "${ROOT_DIR}/docs" ]]; then
  mkdir -p "${STAGE_DIR}/docs"
  tar -C "${ROOT_DIR}/docs" --exclude='specs' -cf - . | tar -C "${STAGE_DIR}/docs" -xf -
fi
[[ -d "${ROOT_DIR}/ha" ]] && cp -a "${ROOT_DIR}/ha" "${STAGE_DIR}/"

copy_clean_dir() {
  local rel="$1"
  shift
  mkdir -p "${STAGE_DIR}/${rel}"
  tar -C "${ROOT_DIR}/${rel}" \
    --exclude='.git' \
    --exclude='.git/*' \
    --exclude='**/.git' \
    --exclude='node_modules' \
    --exclude='**/node_modules' \
    --exclude='.next' \
    --exclude='target' \
    --exclude='.dm-cache' \
    --exclude='**/.dm-cache' \
    --exclude='.env' \
    --exclude='.env.local' \
    --exclude='*.log' \
    --exclude='.DS_Store' \
    "$@" \
    -cf - . | tar -C "${STAGE_DIR}/${rel}" -xf -
}

# 2. Core, Backend, Frontend (+ Harbor)
echo "  [+] core/"
copy_clean_dir "core" --exclude='dist'

echo "  [+] backend/"
copy_clean_dir "backend" --exclude='dist' --exclude='coverage'

echo "  [+] frontend/ (with harbor)"
copy_clean_dir "frontend" --exclude='harbor/dist' --exclude='playwright-report' --exclude='test-results'

# 3. InfiniGPU (source + Dockerfile.host + scripts + prebuilt infinigpu-diag, no target/ or runtime/)
echo "  [+] infinigpu/"
copy_clean_dir "infinigpu" --exclude='runtime' --exclude='prebuilt'
if [[ -x "${ROOT_DIR}/infinigpu/prebuilt/infinigpu-diag" ]]; then
  echo "  [+] infinigpu/prebuilt/infinigpu-diag (prebuilt headless diagnostic binary)"
  mkdir -p "${STAGE_DIR}/infinigpu/prebuilt"
  cp -a "${ROOT_DIR}/infinigpu/prebuilt/infinigpu-diag" "${STAGE_DIR}/infinigpu/prebuilt/infinigpu-diag"
fi

# 4. Helios (source + Dockerfile.host + packaging + clean guest bundle without test suites)
echo "  [+] helios/"
copy_clean_dir "helios" --exclude='packaging/guest/windows-runtimes'
if [[ -d "${ROOT_DIR}/helios/target/windows-guest-bundle" ]]; then
  # Guard against shipping stale WDDM drivers when any KMD/UMD11 source is newer than staged drivers/helios_kmd/.
  for pair in \
    "helios/dm/helios-kmd/src:helios/target/windows-guest-bundle/drivers/helios_kmd/helios_kmd.sys" \
    "helios/dm/helios-umd11/src:helios/target/windows-guest-bundle/drivers/helios_kmd/helios_umd11.dll" \
    "helios/dm/helios-umd11/src:helios/target/windows-guest-bundle/drivers/helios_kmd/helios_umd11_32.dll"; do
    src_dir="${ROOT_DIR}/${pair%%:*}"
    dst_bin="${ROOT_DIR}/${pair##*:}"
    if [[ -d "${src_dir}" ]]; then
      if [[ ! -f "${dst_bin}" ]]; then
        echo "ERROR: Missing staged WDDM driver ${pair##*:}. Run helios/packaging/guest/build-windows-bundle.sh --with-wddm first!" >&2
        exit 1
      fi
      newer_src="$(find "${src_dir}" -type f -name '*.dm' -newer "${dst_bin}" -print -quit 2>/dev/null || true)"
      if [[ -n "${newer_src}" ]]; then
        echo "ERROR: Stale Windows guest driver ${pair##*:} (older than ${newer_src}). Run helios/packaging/guest/build-windows-bundle.sh --with-wddm first!" >&2
        exit 1
      fi
    fi
  done
  echo "  [+] helios/target/windows-guest-bundle/ (Linux & Windows guest GPU drivers)"
  mkdir -p "${STAGE_DIR}/helios/target/windows-guest-bundle"
  tar -C "${ROOT_DIR}/helios/target/windows-guest-bundle" \
    --exclude='bin/helios-gpu-suite*' \
    --exclude='test_d3d11*' \
    --exclude='test_ogl*' \
    --exclude='test_d3d12*' \
    --exclude='*/test_d3d11*' \
    --exclude='*/test_ogl*' \
    --exclude='*/test_d3d12*' \
    --exclude='*.log' \
    -cf - . | tar -C "${STAGE_DIR}/helios/target/windows-guest-bundle" -xf -
fi

# 5. Hyperion (source + prebuilt hyperion VMM binary, no images/ or .dm-cache/)
if [[ -d "${ROOT_DIR}/hyperion/src" ]]; then
  if [[ ! -x "${ROOT_DIR}/hyperion/build/hyperion" ]]; then
    echo "ERROR: Missing prebuilt hyperion/build/hyperion. Run ./scripts/build-from-source.sh --hyperion first!" >&2
    exit 1
  fi
  newer_hyp="$(find "${ROOT_DIR}/hyperion/src" -type f -name '*.dm' -newer "${ROOT_DIR}/hyperion/build/hyperion" -print -quit 2>/dev/null || true)"
  if [[ -n "${newer_hyp}" ]]; then
    echo "ERROR: Stale hyperion/build/hyperion (older than ${newer_hyp}). Run ./scripts/build-from-source.sh --hyperion first!" >&2
    exit 1
  fi
fi
echo "  [+] hyperion/"
copy_clean_dir "hyperion" --exclude='images' --exclude='.dm-cache' --exclude='build'
if [[ -x "${ROOT_DIR}/hyperion/build/hyperion" ]]; then
  echo "  [+] hyperion/build/hyperion (prebuilt VMM binary)"
  mkdir -p "${STAGE_DIR}/hyperion/build"
  cp -a "${ROOT_DIR}/hyperion/build/hyperion" "${STAGE_DIR}/hyperion/build/hyperion"
fi

# 6. Agent (source + install scripts + prebuilt Linux/Windows binaries)
# Guard against shipping stale agent/prebuilt binaries or install scripts (prevents RC-06 / Winsock2 wedge regressions).
for pair in \
  "agent/src:agent/prebuilt/binaries/linux/infinibay-agent:*.rs" \
  "agent/src:agent/prebuilt/binaries/linux/hyperbus-bridge:*.rs" \
  "agent/src:agent/prebuilt/binaries/windows/infinibay-agent.exe:*.rs" \
  "agent/install/install-windows.ps1:agent/prebuilt/install/install-windows.ps1:*" \
  "agent/install/install-linux.sh:agent/prebuilt/install/install-linux.sh:*"; do
  IFS=':' read -r src_rel dst_rel pat <<< "${pair}"
  src_path="${ROOT_DIR}/${src_rel}"
  dst_path="${ROOT_DIR}/${dst_rel}"
  if [[ -e "${src_path}" ]]; then
    if [[ ! -f "${dst_path}" ]]; then
      echo "ERROR: Missing staged agent asset ${dst_rel}. Run ./scripts/build-from-source.sh --agent first!" >&2
      exit 1
    fi
    if [[ -d "${src_path}" ]]; then
      newer_agent="$(find "${src_path}" -type f -name "${pat}" -newer "${dst_path}" -print -quit 2>/dev/null || true)"
      if [[ -n "${newer_agent}" ]]; then
        echo "ERROR: Stale agent binary ${dst_rel} (older than ${newer_agent}). Run ./scripts/build-from-source.sh --agent first!" >&2
        exit 1
      fi
    elif ! cmp -s "${src_path}" "${dst_path}"; then
      echo "ERROR: Staged agent script ${dst_rel} differs from ${src_rel}. Run ./scripts/build-from-source.sh --agent first!" >&2
      exit 1
    fi
  fi
done
echo "  [+] agent/"
copy_clean_dir "agent" --exclude='build'

# Stamp VERSION and .prebuilt-version consistently so offline/RC tarball installs skip redundant downloads
if [[ -n "$RELEASE_VERSION" ]]; then
  printf '%s\n' "$RELEASE_VERSION" > "${STAGE_DIR}/VERSION"
  printf '%s\n' "$RELEASE_VERSION" > "${STAGE_DIR}/.prebuilt-version"
fi

# Ensure executable permissions on all scripts
chmod +x \
  "${STAGE_DIR}/infinibay-init.sh" \
  "${STAGE_DIR}/dev.sh" \
  "${STAGE_DIR}/infinibay-cluster.sh" \
  "${STAGE_DIR}/infinibay-support-bundle.sh" \
  "${STAGE_DIR}/scripts/generate-gpu-overlay.sh" \
  "${STAGE_DIR}/scripts/release.sh" \
  "${STAGE_DIR}/scripts/build-from-source.sh" \
  "${STAGE_DIR}/scripts/build-dm-toolchain.sh" \
  "${STAGE_DIR}/scripts/diag-verify" \
  "${STAGE_DIR}/scripts/infinibay-guest-diag.sh" \
  "${STAGE_DIR}/infinigpu/prebuilt/infinigpu-diag" \
  "${STAGE_DIR}"/infinigpu/scripts/*.sh 2>/dev/null || true

# Safety verification: make sure zero .git dirs and zero .env secrets slipped in
if find "$STAGE_DIR" -name ".git" -o -name ".env" | grep -q .; then
  echo "ERROR: Found stray .git or .env inside staged package!" >&2
  find "$STAGE_DIR" -name ".git" -o -name ".env" >&2
  exit 1
fi

echo "==> Compressing ${OUT_PATH}..."
if command -v pigz >/dev/null 2>&1; then
  tar -C "$STAGE_BASE" -cf - "$PKG_DIR_NAME" | pigz -6 > "$OUT_PATH"
else
  tar -C "$STAGE_BASE" -czf "$OUT_PATH" "$PKG_DIR_NAME"
fi

(cd "$(dirname "$OUT_PATH")" && sha256sum "$(basename "$OUT_PATH")" > "$(basename "$OUT_PATH").sha256")

echo ""
echo "==> Package created successfully:"
ls -lh "$OUT_PATH" "${OUT_PATH}.sha256"
echo ""
echo "Recipient quick start:"
echo "  sha256sum -c $(basename "$OUT_PATH").sha256"
echo "  tar -xzf $(basename "$OUT_PATH")"
echo "  cd ${PKG_DIR_NAME}"
echo "  ./infinibay-init.sh"
