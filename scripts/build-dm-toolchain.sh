#!/usr/bin/env bash
# Build the shared Demantoid + LLVM 23 Docker toolchain image (`infinibay-dm-toolchain:local`)
# used as the builder base by both `infinigpu/Dockerfile.host` and `helios/Dockerfile.host`.
#
# Prefers a local Demantoid checkout (`DEMANTOID_DIR`, sibling `../Demantoid`, or
# `.build-tools/demantoid`) and streams ONLY Cargo.toml, Cargo.lock, crates/, and std/
# (never target/ or .git/). Falls back to cloning `DEMANTOID_REPO` inside Docker when
# no local checkout is present.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE_TAG="${DM_TOOLCHAIN_IMAGE:-infinibay-dm-toolchain:local}"
DEMANTOID_REPO="${DEMANTOID_REPO:-https://github.com/Infinibay/demantoid.git}"
DEMANTOID_REF="${DEMANTOID_REF:-main}"
LLVM_VERSION="${LLVM_VERSION:-23}"

IF_MISSING=false
FORCE=false
NO_CACHE=false

usage() {
  cat <<EOF
Usage: ./scripts/build-dm-toolchain.sh [options]

Options:
  --if-missing      Skip build if '${IMAGE_TAG}' already exists locally
  --force           Always rebuild '${IMAGE_TAG}'
  --no-cache        Pass --no-cache to docker build
  --image <tag>     Override target image tag (default: ${IMAGE_TAG})
  --ref <branch>    Git ref for remote fallback (default: ${DEMANTOID_REF})
  -h, --help        Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --if-missing) IF_MISSING=true; shift ;;
    --force) FORCE=true; IF_MISSING=false; shift ;;
    --no-cache) NO_CACHE=true; shift ;;
    --image)
      [[ $# -ge 2 ]] || { echo "ERROR: --image requires a value" >&2; exit 1; }
      IMAGE_TAG="$2"; shift 2 ;;
    --ref)
      [[ $# -ge 2 ]] || { echo "ERROR: --ref requires a value" >&2; exit 1; }
      DEMANTOID_REF="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: Unknown option: $1" >&2; usage >&2; exit 1 ;;
  esac
done

DOCKER_BIN=(docker)
if ! docker info >/dev/null 2>&1; then
  if command -v sudo >/dev/null 2>&1 && sudo -n docker info >/dev/null 2>&1; then
    DOCKER_BIN=(sudo docker)
  fi
fi

if [[ "$IF_MISSING" == "true" && "$FORCE" != "true" ]]; then
  if "${DOCKER_BIN[@]}" image inspect "$IMAGE_TAG" >/dev/null 2>&1; then
    echo "  [OK] Demantoid toolchain image already present: ${IMAGE_TAG}"
    exit 0
  fi
fi

LOCAL_DM_DIR=""
for candidate in \
  "${DEMANTOID_DIR:-}" \
  "${ROOT_DIR}/../Demantoid" \
  "${ROOT_DIR}/../demantoid" \
  "${ROOT_DIR}/.build-tools/demantoid"; do
  if [[ -n "$candidate" && -f "${candidate}/Cargo.toml" && -d "${candidate}/crates" && -d "${candidate}/std" ]]; then
    LOCAL_DM_DIR="$(cd "$candidate" && pwd)"
    break
  fi
done

BUILD_ARGS=(
  --build-arg "LLVM_VERSION=${LLVM_VERSION}"
  -t "${IMAGE_TAG}"
)
if [[ "$NO_CACHE" == "true" ]]; then
  BUILD_ARGS+=(--no-cache)
fi

if [[ -n "$LOCAL_DM_DIR" ]]; then
  DM_REV="$(git -C "$LOCAL_DM_DIR" rev-parse --short HEAD 2>/dev/null || echo 'local')"
  echo "==> Building ${IMAGE_TAG} from local Demantoid (${LOCAL_DM_DIR} @ ${DM_REV})..."
  STAGE_DIR="$(mktemp -d)"
  trap 'rm -rf "$STAGE_DIR"' EXIT
  cp "${ROOT_DIR}/Dockerfile.dm-toolchain" "${STAGE_DIR}/Dockerfile.dm-toolchain"
  cp "${LOCAL_DM_DIR}/Cargo.toml" "${LOCAL_DM_DIR}/Cargo.lock" "${STAGE_DIR}/"
  cp -a "${LOCAL_DM_DIR}/crates" "${STAGE_DIR}/crates"
  cp -a "${LOCAL_DM_DIR}/std" "${STAGE_DIR}/std"
  "${DOCKER_BIN[@]}" build \
    -f "${STAGE_DIR}/Dockerfile.dm-toolchain" \
    --build-arg "DEMANTOID_SOURCE=local" \
    "${BUILD_ARGS[@]}" \
    "${STAGE_DIR}"
else
  echo "==> Building ${IMAGE_TAG} from git (${DEMANTOID_REPO} @ ${DEMANTOID_REF})..."
  STAGE_DIR="$(mktemp -d)"
  trap 'rm -rf "$STAGE_DIR"' EXIT
  cp "${ROOT_DIR}/Dockerfile.dm-toolchain" "${STAGE_DIR}/Dockerfile.dm-toolchain"
  "${DOCKER_BIN[@]}" build \
    -f "${STAGE_DIR}/Dockerfile.dm-toolchain" \
    --build-arg "DEMANTOID_SOURCE=git" \
    --build-arg "DEMANTOID_REPO=${DEMANTOID_REPO}" \
    --build-arg "DEMANTOID_REF=${DEMANTOID_REF}" \
    "${BUILD_ARGS[@]}" \
    "${STAGE_DIR}"
fi

echo "  [OK] Built Demantoid toolchain image: ${IMAGE_TAG}"
