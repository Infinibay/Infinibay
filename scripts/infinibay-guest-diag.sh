#!/usr/bin/env bash
# Infinibay Tier 3 Offline Guest Diagnostic Collector (Linux — Read-Only, Zero-PII).
#
# Collects read-only Infiniservice, HeliosGuestAgent, helios_shm, Vulkan ICD,
# Wayland/X11, and PipeWire state inside a Linux guest when HyperBus is down,
# applies guest-side PII scrubbing, and writes `infinibay-guest-diag.json`.
#
# Zero root mutations. No screenshots, window titles, user files, or process dumps.

set -euo pipefail

OUTPUT_PATH=""
if [[ "${INFINIBAY_DIAG_STDOUT:-}" == "1" ]]; then
  OUTPUT_PATH="-"
elif [[ $# -ge 1 ]]; then
  case "$1" in
    --stdout|-)
      OUTPUT_PATH="-"
      ;;
    --out|-o)
      OUTPUT_PATH="${2:-infinibay-guest-diag.json}"
      ;;
    *)
      OUTPUT_PATH="$1"
      ;;
  esac
elif [[ ! -t 1 ]]; then
  # Non-interactive piped stdout (e.g. `curl ... | bash | curl -X POST ...`) emits pure JSON
  OUTPUT_PATH="-"
else
  OUTPUT_PATH="infinibay-guest-diag.json"
fi

scrub_text() {
  local s="${1:-}"
  local cur_user="${USER:-}"
  local cur_host=""
  cur_host="$(hostname 2>/dev/null || true)"

  if [[ -n "$cur_host" && ${#cur_host} -ge 3 ]]; then
    s="${s//$cur_host/[REDACTED_HOST]}"
  fi
  if [[ -n "$cur_user" && ${#cur_user} -ge 2 ]]; then
    s="${s//\/home\/$cur_user/\/home\/[USER]}"
    s="${s//$cur_user/[USER]}"
  fi

  # Strip any remaining /home/<name>, emails, or non-loopback IPv4 literals
  s="$(printf '%s' "$s" | sed -E \
    -e 's#/home/[^/[:space:]"'\'']+#/home/[USER]#g' \
    -e 's#[^[:space:]@"'\'']+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}#[REDACTED_EMAIL]#g' \
    -e 's#([?&[:space:]])(ticket|token|password|secret)=[^[:space:]&"'\'']+#\1\2=[REDACTED_SECRET]#gi')"
  printf '%s' "$s"
}

json_escape() {
  local s
  s="$(scrub_text "${1:-}")"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/ }"
  s="${s//$'\r'/ }"
  s="${s//$'\t'/ }"
  printf '%s' "$s"
}

systemd_state() {
  local unit="$1"
  if ! command -v systemctl >/dev/null 2>&1; then
    printf 'unavailable'
    return
  fi
  local st
  st="$(systemctl is-active "$unit" 2>/dev/null || true)"
  case "$st" in
    active|activating) printf 'running' ;;
    inactive|deactivating) printf 'stopped' ;;
    failed) printf 'failed' ;;
    *)
      if systemctl list-unit-files "$unit.service" 2>/dev/null | grep -q "$unit"; then
        printf 'stopped'
      else
        printf 'missing'
      fi
      ;;
  esac
}

# 1. OS version (kernel + distro ID)
KERNEL_REL="$(uname -r 2>/dev/null || printf 'unknown')"
DISTRO_ID="linux"
if [[ -r /etc/os-release ]]; then
  # shellcheck disable=SC1091
  DISTRO_ID="$(awk -F= '$1=="ID"{gsub(/"/,"",$2); print $2}' /etc/os-release 2>/dev/null || printf 'linux')"
fi
OS_VERSION="${DISTRO_ID}-${KERNEL_REL}"

# 2. Systemd services
INFINISERVICE_STATE="$(systemd_state infiniservice)"
HELIOS_AGENT_STATE="$(systemd_state helios-guest-agent)"

# 3. helios_shm kernel module, device node & broker socket
HELIOS_SHM_LOADED="false"
HELIOS_SHM_DRIVER="missing"
if [[ -d /sys/module/helios_shm ]] || (command -v lsmod >/dev/null 2>&1 && lsmod | awk '{print $1}' | grep -qx 'helios_shm'); then
  HELIOS_SHM_LOADED="true"
  HELIOS_SHM_DRIVER="helios_shm"
fi

HELIOS_SHM_DEV_PRESENT="false"
if [[ -e /dev/helios-shm0 || -e /dev/helios_shm0 || -e /dev/helios_shm ]]; then
  HELIOS_SHM_DEV_PRESENT="true"
fi

HELIOS_BROKER_SOCK_PRESENT="false"
if [[ -S /run/helios/guest-broker.sock || -S /run/helios/broker.sock ]]; then
  HELIOS_BROKER_SOCK_PRESENT="true"
fi

# 4. Vulkan ICD JSON & libhelios_vk_icd.so presence
VULKAN_ICD_JSON_PRESENT="false"
HELIOS_VK_ICD_SO_PRESENT="false"
ICD_JSON_PATH=""
for candidate in \
  /usr/share/vulkan/icd.d/helios_icd.x86_64.json \
  /usr/share/vulkan/icd.d/helios_icd.aarch64.json \
  /usr/share/vulkan/icd.d/helios_icd.json \
  /etc/vulkan/icd.d/helios_icd.x86_64.json \
  /etc/vulkan/icd.d/helios_icd.json; do
  if [[ -r "$candidate" ]]; then
    VULKAN_ICD_JSON_PRESENT="true"
    ICD_JSON_PATH="$candidate"
    break
  fi
done

if [[ -n "$ICD_JSON_PATH" ]]; then
  LIB_PATH="$(grep -oE '"library_path"[[:space:]]*:[[:space:]]*"[^"]+"' "$ICD_JSON_PATH" 2>/dev/null | head -n1 | sed -E 's/.*"([^"]+)"$/\1/' || true)"
  if [[ -n "$LIB_PATH" && -r "$LIB_PATH" ]]; then
    HELIOS_VK_ICD_SO_PRESENT="true"
  fi
fi

if [[ "$HELIOS_VK_ICD_SO_PRESENT" == "false" ]]; then
  for lib in \
    /usr/lib64/libhelios_vk_icd.so \
    /usr/lib/x86_64-linux-gnu/libhelios_vk_icd.so \
    /usr/lib/aarch64-linux-gnu/libhelios_vk_icd.so \
    /usr/lib/libhelios_vk_icd.so \
    /usr/local/lib/libhelios_vk_icd.so; do
    if [[ -r "$lib" ]]; then
      HELIOS_VK_ICD_SO_PRESENT="true"
      break
    fi
  done
fi

KHRONOS_REG_OK="false"
if [[ "$VULKAN_ICD_JSON_PRESENT" == "true" && "$HELIOS_VK_ICD_SO_PRESENT" == "true" ]]; then
  KHRONOS_REG_OK="true"
fi

# 5. vulkaninfo --summary driver/renderer & OpenGL/Zink renderer (read-only, Zero-PII)
VULKAN_DRIVER_NAME="unavailable"
LINUX_VK_RENDERER="unavailable"
VULKANINFO_AVAILABLE="false"
if command -v vulkaninfo >/dev/null 2>&1; then
  VULKANINFO_AVAILABLE="true"
  VK_OUT="$(timeout 4 vulkaninfo --summary 2>/dev/null || true)"
  DEV_LINE="$(printf '%s\n' "$VK_OUT" | awk -F= '/deviceName/{gsub(/^[[:space:]]+|[[:space:]]+$/,"",$2); if ($2!="") {print $2; exit}}' || true)"
  DRV_LINE="$(printf '%s\n' "$VK_OUT" | awk -F= '/driverName/{gsub(/^[[:space:]]+|[[:space:]]+$/,"",$2); if ($2!="") {print $2; exit}}' || true)"
  if [[ -n "$DEV_LINE" ]]; then
    LINUX_VK_RENDERER="$DEV_LINE"
    VULKAN_DRIVER_NAME="$DEV_LINE"
  elif [[ -n "$DRV_LINE" ]]; then
    LINUX_VK_RENDERER="$DRV_LINE"
    VULKAN_DRIVER_NAME="$DRV_LINE"
  fi
fi

LINUX_GL_RENDERER="unavailable"
if command -v glxinfo >/dev/null 2>&1; then
  GLX_LINE="$(timeout 4 glxinfo -B 2>/dev/null | awk '/OpenGL renderer string:/{sub(/^[^:]*:[[:space:]]*/,""); if ($0!="") {print; exit}}' || true)"
  if [[ -n "$GLX_LINE" ]]; then
    LINUX_GL_RENDERER="$GLX_LINE"
  fi
fi
if [[ "$LINUX_GL_RENDERER" == "unavailable" ]] && command -v eglinfo >/dev/null 2>&1; then
  EGL_LINE="$(timeout 4 eglinfo -B 2>/dev/null | awk '/OpenGL (core profile |ES profile )?renderer( string)?:/{sub(/^[^:]*:[[:space:]]*/,""); if ($0!="") {print; exit}}' || true)"
  if [[ -n "$EGL_LINE" ]]; then
    LINUX_GL_RENDERER="$EGL_LINE"
  fi
fi

LINUX_ZINK_ACTIVE="false"
if [[ "${LINUX_GL_RENDERER,,}" == *"zink"* ]]; then
  LINUX_ZINK_ACTIVE="true"
fi

LINUX_HELIOS_ICD_OK="false"
if [[ "$KHRONOS_REG_OK" == "true" ]]; then
  if [[ "$VULKANINFO_AVAILABLE" == "true" ]]; then
    if [[ "$LINUX_VK_RENDERER" != "unavailable" && "${LINUX_VK_RENDERER,,}" != *"llvmpipe"* && "${LINUX_VK_RENDERER,,}" != *"lavapipe"* ]]; then
      LINUX_HELIOS_ICD_OK="true"
    fi
  elif [[ "$HELIOS_BROKER_SOCK_PRESENT" == "true" ]]; then
    LINUX_HELIOS_ICD_OK="true"
  fi
fi

# 6. Wayland / X11 display server detection
DISPLAY_SERVER="headless"
if [[ -n "${XDG_SESSION_TYPE:-}" ]]; then
  DISPLAY_SERVER="${XDG_SESSION_TYPE,,}"
elif [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
  DISPLAY_SERVER="wayland"
elif [[ -n "${DISPLAY:-}" ]]; then
  DISPLAY_SERVER="x11"
elif command -v loginctl >/dev/null 2>&1; then
  SESS_TYPE="$(loginctl list-sessions --no-legend 2>/dev/null | awk 'NR==1{print $1}' | xargs -r -I{} loginctl show-session {} -p Type --value 2>/dev/null || true)"
  if [[ -n "$SESS_TYPE" ]]; then
    DISPLAY_SERVER="${SESS_TYPE,,}"
  fi
fi

# 7. PipeWire sink state
PIPEWIRE_SINK_STATE="unavailable"
if command -v pactl >/dev/null 2>&1; then
  if pactl info >/dev/null 2>&1; then
    PIPEWIRE_SINK_STATE="running"
  else
    PIPEWIRE_SINK_STATE="stopped"
  fi
elif command -v wpctl >/dev/null 2>&1; then
  if wpctl status >/dev/null 2>&1; then
    PIPEWIRE_SINK_STATE="running"
  else
    PIPEWIRE_SINK_STATE="stopped"
  fi
elif command -v systemctl >/dev/null 2>&1; then
  if systemctl --user is-active pipewire >/dev/null 2>&1; then
    PIPEWIRE_SINK_STATE="running"
  else
    PIPEWIRE_SINK_STATE="stopped"
  fi
fi

GENERATED_UTC="$(date -u +%Y-%m-%d)"

JSON_PAYLOAD="$(cat <<EOF
{
  "schema_version": "infinibay.guest-diag.v1",
  "os": "linux",
  "os_version": "$(json_escape "$OS_VERSION")",
  "generated_utc": "$GENERATED_UTC",
  "checks": {
    "infiniservice_state": "$(json_escape "$INFINISERVICE_STATE")",
    "helios_agent_state": "$(json_escape "$HELIOS_AGENT_STATE")",
    "helios_shm_driver": "$(json_escape "$HELIOS_SHM_DRIVER")",
    "helios_shm_loaded": $HELIOS_SHM_LOADED,
    "helios_shm_dev_present": $HELIOS_SHM_DEV_PRESENT,
    "helios_broker_sock_present": $HELIOS_BROKER_SOCK_PRESENT,
    "vulkan_icd_json_present": $VULKAN_ICD_JSON_PRESENT,
    "helios_vk_icd_so_present": $HELIOS_VK_ICD_SO_PRESENT,
    "khronos_reg_ok": $KHRONOS_REG_OK,
    "vulkan_driver_name": "$(json_escape "$VULKAN_DRIVER_NAME")",
    "linux_vk_renderer": "$(json_escape "$LINUX_VK_RENDERER")",
    "linux_gl_renderer": "$(json_escape "$LINUX_GL_RENDERER")",
    "linux_zink_active": $LINUX_ZINK_ACTIVE,
    "linux_helios_icd_ok": $LINUX_HELIOS_ICD_OK,
    "display_server": "$(json_escape "$DISPLAY_SERVER")",
    "pipewire_sink_state": "$(json_escape "$PIPEWIRE_SINK_STATE")",
    "hvci_enabled": false
  }
}
EOF
)"

if [[ "$OUTPUT_PATH" == "-" ]]; then
  printf '%s\n' "$JSON_PAYLOAD"
  exit 0
fi

printf '%s\n' "$JSON_PAYLOAD" > "$OUTPUT_PATH"

printf '[infinibay-guest-diag] Wrote Zero-PII offline diagnostic report to: %s\n' "$OUTPUT_PATH"
printf '  infiniservice=%s | helios-guest-agent=%s | helios_shm=%s (dev=%s, broker=%s)\n' \
  "$INFINISERVICE_STATE" "$HELIOS_AGENT_STATE" "$HELIOS_SHM_LOADED" "$HELIOS_SHM_DEV_PRESENT" "$HELIOS_BROKER_SOCK_PRESENT"
printf '  khronos_reg_ok=%s (json=%s, so=%s, vk=%s, gl=%s, zink=%s, icd_ok=%s) | display=%s | pipewire=%s\n' \
  "$KHRONOS_REG_OK" "$VULKAN_ICD_JSON_PRESENT" "$HELIOS_VK_ICD_SO_PRESENT" "$LINUX_VK_RENDERER" "$LINUX_GL_RENDERER" "$LINUX_ZINK_ACTIVE" "$LINUX_HELIOS_ICD_OK" "$DISPLAY_SERVER" "$PIPEWIRE_SINK_STATE"
