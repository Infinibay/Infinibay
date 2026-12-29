#!/usr/bin/env bash
# Auto-generates a host-specific GPU Docker Compose override (default:
# docker-compose.gpu.local.yml) tailored to the current host's actual hardware
# (NVIDIA with 1..N GPUs, AMD, or Intel) and kernel devices
# (/dev/vhost-net, /dev/vhost-vsock, /dev/udmabuf).
#
# Never hardcodes /dev/nvidia1 or raw distro-specific NVIDIA JSON paths so the
# same repository works cleanly on any Linux GPU host (Arch, Debian, Ubuntu,
# Fedora, RHEL, etc.).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET_SERVICE="backend"
OUT_FILE="${ROOT_DIR}/docker-compose.gpu.local.yml"

usage() {
  cat <<EOF
Usage: $0 [--service <backend|compute-agent>] [--out <path>]

Options:
  --service <name>  Target compute service name in Compose (default: backend)
  --out <path>      Output YAML file path (default: docker-compose.gpu.local.yml)
  -h, --help        Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --service)
      if [[ $# -lt 2 ]]; then
        echo "ERROR: --service requires a value (backend or compute-agent)." >&2
        exit 1
      fi
      TARGET_SERVICE="$2"
      shift 2
      ;;
    --out)
      if [[ $# -lt 2 ]]; then
        echo "ERROR: --out requires a file path." >&2
        exit 1
      fi
      OUT_FILE="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

case "$TARGET_SERVICE" in
  backend|compute-agent) ;;
  *)
    echo "ERROR: Invalid --service '${TARGET_SERVICE}'. Expected 'backend' or 'compute-agent'." >&2
    exit 1
    ;;
esac

first_existing() {
  local p
  for p in "$@"; do
    if [[ -f "$p" ]]; then
      echo "$p"
      return 0
    fi
  done
  return 1
}

HAS_NVIDIA=false
if [[ -c /dev/nvidiactl ]]; then
  HAS_NVIDIA=true
fi

NVIDIA_STAGE_DIR="${ROOT_DIR}/infinigpu/runtime/nvidia-egl"
STAGED_EGL_VENDOR_JSON=""
STAGED_EGL_GBM_JSON=""
STAGED_VK_ICD_JSON=""

# Collect host-specific NVIDIA devices that ACTUALLY exist on this machine
NVIDIA_DEVICES=()
if [[ "$HAS_NVIDIA" == "true" ]]; then
  shopt -s nullglob
  for dev in /dev/nvidia[0-9]* /dev/nvidiactl /dev/nvidia-modeset /dev/nvidia-uvm /dev/nvidia-uvm-tools; do
    if [[ -c "$dev" ]]; then
      NVIDIA_DEVICES+=("$dev")
    fi
  done
  shopt -u nullglob

  # Stage host NVIDIA userspace libs if missing or if host driver version changed
  HOST_DRIVER_VER=""
  if [[ -r /sys/module/nvidia/version ]]; then
    HOST_DRIVER_VER="$(tr -d '[:space:]' < /sys/module/nvidia/version)"
  fi
  STAGED_DRIVER_VER=""
  if [[ -r "${NVIDIA_STAGE_DIR}/.driver_version" ]]; then
    STAGED_DRIVER_VER="$(tr -d '[:space:]' < "${NVIDIA_STAGE_DIR}/.driver_version")"
  fi

  NEED_STAGE=0
  if [[ ! -e "${NVIDIA_STAGE_DIR}/libcuda.so.1" ]]; then
    NEED_STAGE=1
  elif [[ -n "$HOST_DRIVER_VER" && "$STAGED_DRIVER_VER" != "$HOST_DRIVER_VER" ]]; then
    NEED_STAGE=1
  elif compgen -G "/usr/lib/libnvidia-rtcore.so.*" >/dev/null \
    || compgen -G "/usr/lib/x86_64-linux-gnu/libnvidia-rtcore.so.*" >/dev/null \
    || compgen -G "/usr/lib64/libnvidia-rtcore.so.*" >/dev/null; then
    if ! compgen -G "${NVIDIA_STAGE_DIR}/libnvidia-rtcore.so.*" >/dev/null; then
      NEED_STAGE=1
    fi
  fi
  if [[ "$NEED_STAGE" -eq 1 && -x "${ROOT_DIR}/infinigpu/scripts/stage-nvidia-egl.sh" ]]; then
    "${ROOT_DIR}/infinigpu/scripts/stage-nvidia-egl.sh" >/dev/null
    if [[ -n "$HOST_DRIVER_VER" ]]; then
      printf '%s\n' "$HOST_DRIVER_VER" > "${NVIDIA_STAGE_DIR}/.driver_version"
    fi
  elif [[ -n "$HOST_DRIVER_VER" && -d "$NVIDIA_STAGE_DIR" && ! -f "${NVIDIA_STAGE_DIR}/.driver_version" ]]; then
    printf '%s\n' "$HOST_DRIVER_VER" > "${NVIDIA_STAGE_DIR}/.driver_version"
  fi

  # Generate container-normalized NVIDIA JSON manifests under ${NVIDIA_STAGE_DIR}
  # pointing to /usr/local/lib/nvidia-egl/... so Fedora/RHEL /usr/lib64/ host paths
  # never break inside Debian/Ubuntu containers.
  mkdir -p "${NVIDIA_STAGE_DIR}"

  HOST_VK_ICD_JSON="$(first_existing \
    /usr/share/vulkan/icd.d/nvidia_icd.json \
    /etc/vulkan/icd.d/nvidia_icd.json \
    /usr/share/vulkan/icd.d/nvidia_icd.x86_64.json \
    /etc/vulkan/icd.d/nvidia_icd.x86_64.json || true)"
  VK_API_VERSION="1.3.289"
  if [[ -n "$HOST_VK_ICD_JSON" ]]; then
    DETECTED_API_VER="$(grep -Eo '"api_version"[[:space:]]*:[[:space:]]*"[^"]+"' "$HOST_VK_ICD_JSON" 2>/dev/null | head -n1 | sed -E 's/.*"([^"]+)"$/\1/' || true)"
    if [[ -n "$DETECTED_API_VER" ]]; then
      VK_API_VERSION="$DETECTED_API_VER"
    fi
  fi

  cat > "${NVIDIA_STAGE_DIR}/nvidia_icd.json" <<EOF
{
  "file_format_version": "1.0.1",
  "ICD": {
    "library_path": "/usr/local/lib/nvidia-egl/libGLX_nvidia.so.0",
    "api_version": "${VK_API_VERSION}"
  }
}
EOF
  STAGED_VK_ICD_JSON="./infinigpu/runtime/nvidia-egl/nvidia_icd.json"

  cat > "${NVIDIA_STAGE_DIR}/10_nvidia.json" <<'EOF'
{
  "file_format_version": "1.0.0",
  "ICD": {
    "library_path": "/usr/local/lib/nvidia-egl/libEGL_nvidia.so.0"
  }
}
EOF
  STAGED_EGL_VENDOR_JSON="./infinigpu/runtime/nvidia-egl/10_nvidia.json"

  cat > "${NVIDIA_STAGE_DIR}/15_nvidia_gbm.json" <<'EOF'
{
  "file_format_version": "1.0.0",
  "ICD": {
    "library_path": "/usr/local/lib/nvidia-egl/libnvidia-egl-gbm.so.1"
  }
}
EOF
  STAGED_EGL_GBM_JSON="./infinigpu/runtime/nvidia-egl/15_nvidia_gbm.json"
fi

# Collect optional KVM/vhost/udmabuf devices that exist on this host
COMPUTE_EXTRA_DEVICES=()
HELIOS_EXTRA_DEVICES=()
for dev in /dev/vhost-net /dev/vhost-vsock /dev/udmabuf; do
  if [[ -c "$dev" ]]; then
    COMPUTE_EXTRA_DEVICES+=("$dev")
  fi
done
if [[ -c /dev/vhost-vsock ]]; then
  HELIOS_EXTRA_DEVICES+=("/dev/vhost-vsock")
fi

mkdir -p "$(dirname "$OUT_FILE")"
TMP_FILE="${OUT_FILE}.tmp.$$"
{
  echo "# Auto-generated by scripts/generate-gpu-overlay.sh — do not commit."
  echo "# Target service: ${TARGET_SERVICE}"
  echo "# Host GPU profile: $( [[ "$HAS_NVIDIA" == "true" ]] && echo "NVIDIA (${#NVIDIA_DEVICES[@]} device nodes)" || echo "Mesa/DRM (AMD/Intel)" )"
  echo "services:"

  # --- target compute service (backend or compute-agent) ---
  echo "  ${TARGET_SERVICE}:"
  if [[ ${#COMPUTE_EXTRA_DEVICES[@]} -gt 0 || ${#NVIDIA_DEVICES[@]} -gt 0 ]]; then
    echo "    devices:"
    for dev in "${COMPUTE_EXTRA_DEVICES[@]}"; do
      echo "      - ${dev}:${dev}"
    done
    for dev in "${NVIDIA_DEVICES[@]}"; do
      echo "      - ${dev}:${dev}"
    done
  fi
  if [[ "$HAS_NVIDIA" == "true" ]]; then
    echo "    volumes:"
    echo "      - ./infinigpu/runtime/nvidia-egl:/usr/local/lib/nvidia-egl:ro"
    [[ -n "$STAGED_EGL_VENDOR_JSON" ]] && echo "      - ${STAGED_EGL_VENDOR_JSON}:/usr/share/glvnd/egl_vendor.d/10_nvidia.json:ro"
    [[ -n "$STAGED_EGL_GBM_JSON" ]]    && echo "      - ${STAGED_EGL_GBM_JSON}:/usr/share/egl/egl_external_platform.d/15_nvidia_gbm.json:ro"
    [[ -n "$STAGED_VK_ICD_JSON" ]]     && echo "      - ${STAGED_VK_ICD_JSON}:/usr/share/vulkan/icd.d/nvidia_icd.json:ro"
    echo "    environment:"
    echo "      LD_LIBRARY_PATH: /usr/local/lib/nvidia-egl"
    echo "      GBM_BACKENDS_PATH: /usr/local/lib/nvidia-egl/gbm"
    if [[ -n "$STAGED_EGL_VENDOR_JSON" ]]; then
      echo "      __EGL_VENDOR_LIBRARY_FILENAMES: /usr/share/glvnd/egl_vendor.d/10_nvidia.json:/usr/share/glvnd/egl_vendor.d/50_mesa.json"
    fi
    if [[ -n "$STAGED_VK_ICD_JSON" ]]; then
      echo "      VK_ICD_FILENAMES: /usr/share/vulkan/icd.d/nvidia_icd.json"
    fi
  elif [[ ${#COMPUTE_EXTRA_DEVICES[@]} -eq 0 ]]; then
    echo "    environment: {}"
  fi

  # --- infinigpu-host ---
  if [[ "$HAS_NVIDIA" == "true" ]]; then
    echo "  infinigpu-host:"
    if [[ ${#NVIDIA_DEVICES[@]} -gt 0 ]]; then
      echo "    devices:"
      for dev in "${NVIDIA_DEVICES[@]}"; do
        echo "      - ${dev}:${dev}"
      done
    fi
    echo "    volumes:"
    echo "      - ./infinigpu/runtime/nvidia-egl:/usr/local/lib/nvidia-egl:ro"
    [[ -n "$STAGED_EGL_VENDOR_JSON" ]] && echo "      - ${STAGED_EGL_VENDOR_JSON}:/usr/share/glvnd/egl_vendor.d/10_nvidia.json:ro"
    [[ -n "$STAGED_EGL_GBM_JSON" ]]    && echo "      - ${STAGED_EGL_GBM_JSON}:/usr/share/egl/egl_external_platform.d/15_nvidia_gbm.json:ro"
    [[ -n "$STAGED_VK_ICD_JSON" ]]     && echo "      - ${STAGED_VK_ICD_JSON}:/usr/share/vulkan/icd.d/nvidia_icd.json:ro"
    echo "    environment:"
    echo "      LD_LIBRARY_PATH: /usr/local/lib/nvidia-egl"
    if [[ -n "$STAGED_VK_ICD_JSON" ]]; then
      echo "      VK_ICD_FILENAMES: /usr/share/vulkan/icd.d/nvidia_icd.json"
    fi
  fi

  # --- helios-host ---
  if [[ ${#HELIOS_EXTRA_DEVICES[@]} -gt 0 || "$HAS_NVIDIA" == "true" ]]; then
    echo "  helios-host:"
    if [[ ${#HELIOS_EXTRA_DEVICES[@]} -gt 0 || ${#NVIDIA_DEVICES[@]} -gt 0 ]]; then
      echo "    devices:"
      for dev in "${HELIOS_EXTRA_DEVICES[@]}"; do
        echo "      - ${dev}:${dev}"
      done
      for dev in "${NVIDIA_DEVICES[@]}"; do
        echo "      - ${dev}:${dev}"
      done
    fi
    if [[ "$HAS_NVIDIA" == "true" ]]; then
      echo "    volumes:"
      echo "      - ./infinigpu/runtime/nvidia-egl:/usr/local/lib/nvidia-egl:ro"
      [[ -n "$STAGED_EGL_VENDOR_JSON" ]] && echo "      - ${STAGED_EGL_VENDOR_JSON}:/usr/share/glvnd/egl_vendor.d/10_nvidia.json:ro"
      [[ -n "$STAGED_EGL_GBM_JSON" ]]    && echo "      - ${STAGED_EGL_GBM_JSON}:/usr/share/egl/egl_external_platform.d/15_nvidia_gbm.json:ro"
      [[ -n "$STAGED_VK_ICD_JSON" ]]     && echo "      - ${STAGED_VK_ICD_JSON}:/usr/share/vulkan/icd.d/nvidia_icd.json:ro"
      echo "    environment:"
      echo "      LD_LIBRARY_PATH: /usr/local/lib/nvidia-egl"
      if [[ -n "$STAGED_VK_ICD_JSON" ]]; then
        echo "      VK_ICD_FILENAMES: /usr/share/vulkan/icd.d/nvidia_icd.json"
      fi
    fi
  fi
} > "$TMP_FILE"

mv "$TMP_FILE" "$OUT_FILE"
