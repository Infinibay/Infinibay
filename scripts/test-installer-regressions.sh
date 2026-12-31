#!/usr/bin/env bash
# Automated regression test suite for Infinibay root installer, scripts,
# .env.example, and Docker Compose configurations.
# Runs fully isolated in temporary directories with mocked system/docker commands
# where needed — never mutates live .env or running containers.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS_COUNT=0
FAIL_COUNT=0
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  echo "  [PASS] $1"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  echo "  [FAIL] $1" >&2
}

assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    pass "$label"
  else
    fail "$label (expected='$expected', actual='$actual')"
  fi
}

assert_contains() {
  local label="$1" needle="$2" haystack="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    pass "$label"
  else
    fail "$label (missing '$needle')"
  fi
}

assert_not_contains() {
  local label="$1" needle="$2" haystack="$3"
  if [[ "$haystack" != *"$needle"* ]]; then
    pass "$label"
  else
    fail "$label (unexpectedly contained '$needle')"
  fi
}

assert_file_contains() {
  local label="$1" pattern="$2" file="$3"
  if grep -qE -- "$pattern" "$file"; then
    pass "$label"
  else
    fail "$label (pattern '$pattern' not found in $file)"
  fi
}

assert_file_not_contains() {
  local label="$1" pattern="$2" file="$3"
  if ! grep -qE -- "$pattern" "$file"; then
    pass "$label"
  else
    fail "$label (pattern '$pattern' unexpectedly found in $file)"
  fi
}

echo "==> 1. Shell syntax checks (bash -n)"
for script in \
  infinibay-init.sh \
  dev.sh \
  scripts/generate-gpu-overlay.sh \
  scripts/create-release-tarball.sh \
  scripts/build-from-source.sh \
  scripts/build-dm-toolchain.sh \
  scripts/infinibay-guest-diag.sh \
  scripts/release.sh; do
  if bash -n "${ROOT_DIR}/${script}"; then
    pass "bash -n ${script}"
  else
    fail "bash -n ${script}"
  fi
done

echo "==> 2. Docker Compose config validation across all stacks"
COMPOSE_ENV=(
  DB_PASSWORD=testpass
  TOKENKEY=testtoken
  IDENTITY_SECRET_KEY=testid
  INFINIBAY_AGENT_HMAC_SECRET=testhmac
  NODE_IP=10.0.0.10
  NODE_ADDRESS=10.0.0.10
  INFINIBAY_VIP=10.0.0.50
  ETCD_INITIAL_CLUSTER=node1=http://10.0.0.10:2380
  ETCD_CLUSTER_TOKEN=etcdtok
  PATRONI_SUPERUSER_PASSWORD=psup
  PATRONI_REPLICATION_PASSWORD=prep
  PATRONI_RESTAPI_PASSWORD=prest
  KEEPALIVED_INTERFACE=eth0
  KEEPALIVED_AUTH_PASS=kpass
  INFINIBAY_SHARED_STORAGE=/tmp
  INFINIBAY_CLUSTER_TOKEN=cltok
)

run_compose_cfg() {
  env "${COMPOSE_ENV[@]}" "$@"
}

if run_compose_cfg docker compose --env-file /dev/null -f "${ROOT_DIR}/docker-compose.yml" config --quiet; then
  pass "compose config: prod (docker-compose.yml)"
else
  fail "compose config: prod (docker-compose.yml)"
fi

PROD_PORT_OUT="$(env "${COMPOSE_ENV[@]}" PROXY_HTTP_PORT=80 PROXY_HTTP_CONTAINER_PORT=80 \
  docker compose --env-file /dev/null -f "${ROOT_DIR}/docker-compose.yml" config)"
assert_contains "compose prod: Caddy HTTP port parameterized (80:80)" "target: 80" "$PROD_PORT_OUT"
assert_contains "compose prod: published 80" 'published: "80"' "$PROD_PORT_OUT"
assert_file_contains "docker-compose.yml uses cp -af for agent sync" 'cp -af /usr/local/share/infinibay/agent/\.' "${ROOT_DIR}/docker-compose.yml"
assert_file_not_contains "docker-compose.yml no longer uses cp -ru" 'cp -ru /usr/local/share/infinibay/agent/\.' "${ROOT_DIR}/docker-compose.yml"

if run_compose_cfg docker compose --env-file /dev/null -f "${ROOT_DIR}/docker-compose.yml" -f "${ROOT_DIR}/docker-compose.gpu.yml" config --quiet; then
  pass "compose config: prod+gpu"
else
  fail "compose config: prod+gpu"
fi

DEV_OUT="$(env "${COMPOSE_ENV[@]}" BACKEND_PORT=4123 \
  docker compose --env-file /dev/null -f "${ROOT_DIR}/docker-compose.yml" -f "${ROOT_DIR}/docker-compose.dev.yml" config)"
assert_contains "compose dev: frontend NEXT_PUBLIC_BACKEND_HOST honors BACKEND_PORT" "NEXT_PUBLIC_BACKEND_HOST: http://localhost:4123" "$DEV_OUT"
assert_contains "compose dev: frontend NEXT_PUBLIC_GRAPHQL_API_URL honors BACKEND_PORT" "NEXT_PUBLIC_GRAPHQL_API_URL: http://localhost:4123/graphql" "$DEV_OUT"
START_PERIOD_COUNT="$(printf '%s\n' "$DEV_OUT" | grep -c 'start_period: 5m0s' || true)"
assert_eq "compose dev: backend + frontend healthcheck start_period=300s (5m0s)" "2" "$START_PERIOD_COUNT"
assert_file_contains "docker-compose.dev.yml uses cp -af for agent sync" 'cp -af /usr/local/share/infinibay/agent/\.' "${ROOT_DIR}/docker-compose.dev.yml"
assert_file_not_contains "docker-compose.dev.yml no longer uses cp -ru" 'cp -ru /usr/local/share/infinibay/agent/\.' "${ROOT_DIR}/docker-compose.dev.yml"

if run_compose_cfg docker compose --env-file /dev/null -f "${ROOT_DIR}/docker-compose.yml" -f "${ROOT_DIR}/docker-compose.gpu.yml" -f "${ROOT_DIR}/docker-compose.dev.yml" config --quiet; then
  pass "compose config: dev+gpu"
else
  fail "compose config: dev+gpu"
fi

COMPUTE_NO_TOK="$(env NODE_ADDRESS=10.0.0.10 INFINIBAY_VIP=10.0.0.50 INFINIBAY_CLUSTER_TOKEN=cltok INFINIBAY_SHARED_STORAGE=/tmp \
  docker compose --env-file /dev/null -f "${ROOT_DIR}/docker-compose.compute.yml" config)"
assert_contains "compose compute: validates without TOKENKEY and exposes TOKENKEY env" "TOKENKEY:" "$COMPUTE_NO_TOK"
COMPUTE_WITH_TOK="$(run_compose_cfg docker compose --env-file /dev/null -f "${ROOT_DIR}/docker-compose.compute.yml" config)"
assert_contains "compose compute: passes TOKENKEY value" "TOKENKEY: testtoken" "$COMPUTE_WITH_TOK"
assert_file_contains "docker-compose.compute.yml uses cp -af for agent sync" 'cp -af /usr/local/share/infinibay/agent/\.' "${ROOT_DIR}/docker-compose.compute.yml"
assert_file_not_contains "docker-compose.compute.yml no longer uses cp -ru" 'cp -ru /usr/local/share/infinibay/agent/\.' "${ROOT_DIR}/docker-compose.compute.yml"

if run_compose_cfg docker compose --env-file /dev/null -f "${ROOT_DIR}/docker-compose.compute.yml" -f "${ROOT_DIR}/docker-compose.gpu.yml" config --quiet; then
  pass "compose config: compute+gpu"
else
  fail "compose config: compute+gpu"
fi

HA_OUT="$(run_compose_cfg docker compose --env-file /dev/null --profile compute -f "${ROOT_DIR}/docker-compose.yml" -f "${ROOT_DIR}/docker-compose.ha.yml" config)"
HA_COMPUTE_SECTION="$(printf '%s\n' "$HA_OUT" | awk '/^  compute-agent:/{flag=1} /^  [a-zA-Z0-9_-]+:/ && !/^  compute-agent:/{if(flag) exit} flag{print}')"
assert_contains "compose ha compute-agent: seccomp profile attached" "seccomp=./helios/packaging/docker/seccomp-helios-host.json" "$HA_COMPUTE_SECTION"
assert_contains "compose ha compute-agent: ./agent/prebuilt mounted" "/usr/local/share/infinibay/agent" "$HA_COMPUTE_SECTION"
assert_contains "compose ha compute-agent: ./hyperion/build mounted" "/usr/local/lib/hyperion" "$HA_COMPUTE_SECTION"
assert_contains "compose ha compute-agent: hyperion_run mounted" "/run/hyperion" "$HA_COMPUTE_SECTION"
assert_contains "compose ha compute-agent: hyperion_fb mounted" "/dev/shm/hyperion" "$HA_COMPUTE_SECTION"
assert_contains "compose ha compute-agent: INFINIBAY_HYPERVISOR set" "INFINIBAY_HYPERVISOR: hyperion" "$HA_COMPUTE_SECTION"
assert_contains "compose ha compute-agent: INFINIBAY_HYPERION_BIN set" "INFINIBAY_HYPERION_BIN: /usr/local/lib/hyperion/hyperion" "$HA_COMPUTE_SECTION"
assert_contains "compose ha compute-agent: TOKENKEY passed" "TOKENKEY: testtoken" "$HA_COMPUTE_SECTION"
assert_contains "compose ha compute-agent: cp -af agent sync" "cp -af /usr/local/share/infinibay/agent/." "$HA_COMPUTE_SECTION"

if run_compose_cfg docker compose --env-file /dev/null --profile compute -f "${ROOT_DIR}/docker-compose.yml" -f "${ROOT_DIR}/docker-compose.ha.yml" -f "${ROOT_DIR}/ha/docker-compose.compute-gpu.yml" config --quiet; then
  pass "compose config: ha+compute-gpu"
else
  fail "compose config: ha+compute-gpu"
fi

if run_compose_cfg docker compose --env-file /dev/null -f "${ROOT_DIR}/ha/docker-compose.witness.yml" config --quiet; then
  pass "compose config: ha witness"
else
  fail "compose config: ha witness"
fi

echo "==> 3. .env.example, create-release-tarball.sh, build-from-source.sh"
for key in APP_HOST ALLOWED_ORIGINS FRONTEND_URL INFINIBAY_HYPERVISOR; do
  assert_file_contains ".env.example leaves ${key} blank" "^${key}=$" "${ROOT_DIR}/.env.example"
done
assert_file_contains "create-release-tarball.sh includes .env.example" '\.env\.example' "${ROOT_DIR}/scripts/create-release-tarball.sh"
assert_file_contains "create-release-tarball.sh stamps .prebuilt-version" '\.prebuilt-version' "${ROOT_DIR}/scripts/create-release-tarball.sh"
assert_file_contains "create-release-tarball.sh includes Dockerfile.dm-toolchain" 'Dockerfile\.dm-toolchain' "${ROOT_DIR}/scripts/create-release-tarball.sh"
assert_file_contains "create-release-tarball.sh includes build-dm-toolchain.sh" 'build-dm-toolchain\.sh' "${ROOT_DIR}/scripts/create-release-tarball.sh"
assert_file_contains "create-release-tarball.sh includes diag-verify" 'diag-verify' "${ROOT_DIR}/scripts/create-release-tarball.sh"
assert_file_contains "create-release-tarball.sh includes infinibay-guest-diag.ps1" 'infinibay-guest-diag\.ps1' "${ROOT_DIR}/scripts/create-release-tarball.sh"
assert_file_contains "create-release-tarball.sh includes infinibay-guest-diag.sh" 'infinibay-guest-diag\.sh' "${ROOT_DIR}/scripts/create-release-tarball.sh"
assert_file_contains "create-release-tarball.sh includes prebuilt infinigpu-diag" 'infinigpu/prebuilt/infinigpu-diag' "${ROOT_DIR}/scripts/create-release-tarball.sh"
assert_file_contains "create-release-tarball.sh excludes .dm-cache" "--exclude='\.dm-cache'" "${ROOT_DIR}/scripts/create-release-tarball.sh"
assert_file_contains "build-from-source.sh copies agent/target/release/hyperbus_bridge" 'agent/target/release/hyperbus_bridge' "${ROOT_DIR}/scripts/build-from-source.sh"
assert_file_contains "build-from-source.sh scopes Windows agent cross-build to --bin infiniservice" 'cargo build --release --locked --target x86_64-pc-windows-gnu --bin infiniservice' "${ROOT_DIR}/scripts/build-from-source.sh"
assert_file_not_contains "build-from-source.sh removed nonexistent agent/hyperbus-bridge/Cargo.toml" 'agent/hyperbus-bridge/Cargo\.toml' "${ROOT_DIR}/scripts/build-from-source.sh"
assert_file_contains "build-from-source.sh builds infinigpu-diag into infinigpu/prebuilt" 'infinigpu/prebuilt/infinigpu-diag' "${ROOT_DIR}/scripts/build-from-source.sh"
assert_file_contains "release-manifest.json maps helios to demantoid-workspace" '"manifest_type": "demantoid-workspace"' "${ROOT_DIR}/release-manifest.json"
assert_file_contains "release-manifest.json maps helios manifest_file to dm/helios-host/demantoid.toml" '"manifest_file": "dm/helios-host/demantoid.toml"' "${ROOT_DIR}/release-manifest.json"
assert_file_contains "docker-compose.gpu.yml mounts ./infinigpu/prebuilt" '\./infinigpu/prebuilt:/opt/infinibay/infinigpu-prebuilt:ro' "${ROOT_DIR}/docker-compose.gpu.yml"
assert_file_contains "ha/docker-compose.compute-gpu.yml mounts ./infinigpu/prebuilt" '\./infinigpu/prebuilt:/opt/infinibay/infinigpu-prebuilt:ro' "${ROOT_DIR}/ha/docker-compose.compute-gpu.yml"

# Verify strict Demantoid-first build ordering in build-from-source.sh
LINE_DM_ENSURE="$(grep -n '^ensure_dm_compiler$' "${ROOT_DIR}/scripts/build-from-source.sh" | head -n1 | cut -d: -f1)"
LINE_HYP_BUILD="$(grep -n 'if \[\[ "\$BUILD_HYPERION" == "true" \]\]' "${ROOT_DIR}/scripts/build-from-source.sh" | head -n1 | cut -d: -f1)"
LINE_HEL_BUILD="$(grep -n 'if \[\[ "\$BUILD_HELIOS_GUEST" == "true" \]\]' "${ROOT_DIR}/scripts/build-from-source.sh" | head -n1 | cut -d: -f1)"
LINE_DIAG_BUILD="$(grep -n 'if \[\[ "\$BUILD_INFINIGPU_DIAG" == "true" \]\]' "${ROOT_DIR}/scripts/build-from-source.sh" | head -n1 | cut -d: -f1)"
LINE_CLI_BUILD="$(grep -n 'if \[\[ "\$BUILD_CLIENT" == "true" \]\]' "${ROOT_DIR}/scripts/build-from-source.sh" | head -n1 | cut -d: -f1)"
if (( LINE_DM_ENSURE < LINE_HYP_BUILD && LINE_HYP_BUILD < LINE_HEL_BUILD && LINE_HEL_BUILD < LINE_DIAG_BUILD && LINE_DIAG_BUILD < LINE_CLI_BUILD )); then
  pass "build-from-source.sh enforces Demantoid-first ordering (dm -> hyperion -> helios -> infinigpu-diag -> client)"
else
  fail "build-from-source.sh ordering bug (dm=${LINE_DM_ENSURE}, hyp=${LINE_HYP_BUILD}, hel=${LINE_HEL_BUILD}, diag=${LINE_DIAG_BUILD}, cli=${LINE_CLI_BUILD})"
fi

echo "==> 4. scripts/generate-gpu-overlay.sh (flags, NVIDIA JSON normalization, .driver_version, Mesa fallback)"
GPU_SANDBOX="${TMP_ROOT}/gpu-sandbox"
mkdir -p "${GPU_SANDBOX}/scripts" "${GPU_SANDBOX}/infinigpu/scripts" "${GPU_SANDBOX}/infinigpu/runtime/nvidia-egl"
cp "${ROOT_DIR}/scripts/generate-gpu-overlay.sh" "${GPU_SANDBOX}/scripts/generate-gpu-overlay.sh"
chmod +x "${GPU_SANDBOX}/scripts/generate-gpu-overlay.sh"

STAGE_LOG="${GPU_SANDBOX}/stage.log"
cat > "${GPU_SANDBOX}/infinigpu/scripts/stage-nvidia-egl.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
echo "staged" >> "${STAGE_LOG}"
mkdir -p "${GPU_SANDBOX}/infinigpu/runtime/nvidia-egl"
touch "${GPU_SANDBOX}/infinigpu/runtime/nvidia-egl/libcuda.so.1"
touch "${GPU_SANDBOX}/infinigpu/runtime/nvidia-egl/libnvidia-rtcore.so.620.00"
EOF
chmod +x "${GPU_SANDBOX}/infinigpu/scripts/stage-nvidia-egl.sh"

if "${GPU_SANDBOX}/scripts/generate-gpu-overlay.sh" --service invalid >/dev/null 2>&1; then
  fail "generate-gpu-overlay.sh should reject invalid --service"
else
  pass "generate-gpu-overlay.sh rejects invalid --service"
fi

OUT_COMPUTE_AGENT="${GPU_SANDBOX}/out-compute-agent.yml"
"${GPU_SANDBOX}/scripts/generate-gpu-overlay.sh" --service compute-agent --out "$OUT_COMPUTE_AGENT"
assert_file_contains "generate-gpu-overlay.sh --service compute-agent targets compute-agent" '^  compute-agent:$' "$OUT_COMPUTE_AGENT"
assert_file_not_contains "generate-gpu-overlay.sh --service compute-agent does not target backend" '^  backend:$' "$OUT_COMPUTE_AGENT"

if run_compose_cfg docker compose --env-file /dev/null --profile compute \
  -f "${ROOT_DIR}/docker-compose.yml" \
  -f "${ROOT_DIR}/docker-compose.ha.yml" \
  -f "${ROOT_DIR}/ha/docker-compose.compute-gpu.yml" \
  -f "$OUT_COMPUTE_AGENT" config --quiet; then
  pass "compose config: ha+compute-gpu + generated compute-agent local overlay"
else
  fail "compose config: ha+compute-gpu + generated compute-agent local overlay"
fi

# Test NVIDIA JSON normalization and .driver_version re-staging (force HAS_NVIDIA=true in a copy if host lacks /dev/nvidiactl)
GPU_NV_SCRIPT="${GPU_SANDBOX}/scripts/generate-gpu-overlay-nv.sh"
cp "${GPU_SANDBOX}/scripts/generate-gpu-overlay.sh" "$GPU_NV_SCRIPT"
if [[ ! -c /dev/nvidiactl ]]; then
  sed -i 's/if \[\[ -c \/dev\/nvidiactl \]\]; then/if true; then/' "$GPU_NV_SCRIPT"
fi
chmod +x "$GPU_NV_SCRIPT"
rm -f "$STAGE_LOG" "${GPU_SANDBOX}/infinigpu/runtime/nvidia-egl/libcuda.so.1" "${GPU_SANDBOX}/infinigpu/runtime/nvidia-egl/.driver_version"

OUT_NV="${GPU_SANDBOX}/out-nv.yml"
"$GPU_NV_SCRIPT" --service backend --out "$OUT_NV"
assert_file_contains "NVIDIA staged nvidia_icd.json uses /usr/local/lib/nvidia-egl/libGLX_nvidia.so.0" '"/usr/local/lib/nvidia-egl/libGLX_nvidia\.so\.0"' "${GPU_SANDBOX}/infinigpu/runtime/nvidia-egl/nvidia_icd.json"
assert_file_contains "NVIDIA staged 10_nvidia.json uses /usr/local/lib/nvidia-egl/libEGL_nvidia.so.0" '"/usr/local/lib/nvidia-egl/libEGL_nvidia\.so\.0"' "${GPU_SANDBOX}/infinigpu/runtime/nvidia-egl/10_nvidia.json"
assert_file_contains "NVIDIA staged 15_nvidia_gbm.json uses /usr/local/lib/nvidia-egl/libnvidia-egl-gbm.so.1" '"/usr/local/lib/nvidia-egl/libnvidia-egl-gbm\.so\.1"' "${GPU_SANDBOX}/infinigpu/runtime/nvidia-egl/15_nvidia_gbm.json"
assert_file_contains "NVIDIA overlay mounts staged nvidia_icd.json" '\./infinigpu/runtime/nvidia-egl/nvidia_icd\.json:/usr/share/vulkan/icd\.d/nvidia_icd\.json:ro' "$OUT_NV"
assert_file_contains "NVIDIA overlay mounts staged 10_nvidia.json" '\./infinigpu/runtime/nvidia-egl/10_nvidia\.json:/usr/share/glvnd/egl_vendor\.d/10_nvidia\.json:ro' "$OUT_NV"
assert_file_contains "NVIDIA overlay mounts staged 15_nvidia_gbm.json" '\./infinigpu/runtime/nvidia-egl/15_nvidia_gbm\.json:/usr/share/egl/egl_external_platform\.d/15_nvidia_gbm\.json:ro' "$OUT_NV"
assert_file_not_contains "NVIDIA overlay does not bind-mount raw /usr/share host JSONs" '/usr/share/vulkan/icd\.d/nvidia_icd\.json:/usr/share/vulkan' "$OUT_NV"

if [[ -r /sys/module/nvidia/version ]]; then
  HOST_DRV="$(tr -d '[:space:]' < /sys/module/nvidia/version)"
  STAGED_DRV="$(tr -d '[:space:]' < "${GPU_SANDBOX}/infinigpu/runtime/nvidia-egl/.driver_version")"
  assert_eq "NVIDIA .driver_version records /sys/module/nvidia/version" "$HOST_DRV" "$STAGED_DRV"
  STAGE_RUNS_1="$(wc -l < "$STAGE_LOG")"
  "$GPU_NV_SCRIPT" --service backend --out "$OUT_NV"
  STAGE_RUNS_2="$(wc -l < "$STAGE_LOG")"
  assert_eq "NVIDIA matching .driver_version skips re-staging" "$STAGE_RUNS_1" "$STAGE_RUNS_2"
  echo "500.00.00" > "${GPU_SANDBOX}/infinigpu/runtime/nvidia-egl/.driver_version"
  "$GPU_NV_SCRIPT" --service backend --out "$OUT_NV"
  STAGE_RUNS_3="$(wc -l < "$STAGE_LOG")"
  assert_eq "NVIDIA changed .driver_version triggers re-staging" "$((STAGE_RUNS_1 + 1))" "$STAGE_RUNS_3"
  STAGED_DRV_NEW="$(tr -d '[:space:]' < "${GPU_SANDBOX}/infinigpu/runtime/nvidia-egl/.driver_version")"
  assert_eq "NVIDIA .driver_version updated after re-staging" "$HOST_DRV" "$STAGED_DRV_NEW"
else
  pass "NVIDIA .driver_version check skipped (no /sys/module/nvidia/version on host)"
fi

# Mesa/DRM fallback check (force HAS_NVIDIA=false)
GPU_MESA_SCRIPT="${GPU_SANDBOX}/scripts/generate-gpu-overlay-mesa.sh"
sed 's/if \[\[ -c \/dev\/nvidiactl \]\]; then/if false; then/' "${GPU_SANDBOX}/scripts/generate-gpu-overlay.sh" > "$GPU_MESA_SCRIPT"
chmod +x "$GPU_MESA_SCRIPT"
OUT_MESA="${GPU_SANDBOX}/out-mesa.yml"
"$GPU_MESA_SCRIPT" --service backend --out "$OUT_MESA"
assert_file_contains "Mesa/DRM overlay identifies AMD/Intel profile" 'Mesa/DRM \(AMD/Intel\)' "$OUT_MESA"
assert_file_not_contains "Mesa/DRM overlay omits nvidia-egl mount" 'nvidia-egl' "$OUT_MESA"
if run_compose_cfg docker compose --env-file /dev/null -f "${ROOT_DIR}/docker-compose.yml" -f "${ROOT_DIR}/docker-compose.gpu.yml" -f "$OUT_MESA" config --quiet; then
  pass "compose config: prod+gpu + Mesa/DRM local overlay"
else
  fail "compose config: prod+gpu + Mesa/DRM local overlay"
fi

echo "==> 5. infinibay-init.sh unit checks (PATH, awk ENVIRON, distro pkg mapping, GPU gate, modprobe)"
assert_file_contains "infinibay-init.sh adds /usr/sbin:/sbin to PATH without shadowing user bins" '^export PATH="\$\{PATH\}:/usr/sbin:/sbin"' "${ROOT_DIR}/infinibay-init.sh"
assert_file_not_contains "infinibay-init.sh never uses bare \$USER" '"\$USER"|'\''\$USER'\''' "${ROOT_DIR}/infinibay-init.sh"
assert_file_not_contains "infinibay-init.sh never uses pacman -Sy partial upgrade" 'pacman -Sy' "${ROOT_DIR}/infinibay-init.sh"
assert_file_contains "infinibay-init.sh initializes ADD_OUT before etcdctl member add" 'ADD_OUT=""' "${ROOT_DIR}/infinibay-init.sh"
assert_file_contains "infinibay-init.sh gates GPU auto-detect on /dev/dri + renderD or nvidia-smi -L" '\[\[ -d /dev/dri \]\] && \(ls /dev/dri/renderD\* >/dev/null 2>&1 \|\| nvidia-smi -L >/dev/null 2>&1\)' "${ROOT_DIR}/infinibay-init.sh"
assert_file_not_contains "infinibay-init.sh dropped AUTO_YES!=true guard on sudo modprobe" 'elif \[\[ -t 0 && "\$AUTO_YES" != "true" \]\]' "${ROOT_DIR}/infinibay-init.sh"
assert_file_contains "infinibay-init.sh write_env_key_literal uses ENVIRON[\"VAL\"]" 'ENVIRON\["VAL"\]' "${ROOT_DIR}/infinibay-init.sh"

# Verify prerequisite check (Step 1) occurs BEFORE openssl rand and release.sh fetch
LINE_STEP1="$(grep -n 'Checking host prerequisites' "${ROOT_DIR}/infinibay-init.sh" | head -n1 | cut -d: -f1)"
LINE_ADMIN_RAND="$(grep -n 'openssl rand -base64 18' "${ROOT_DIR}/infinibay-init.sh" | head -n1 | cut -d: -f1)"
LINE_RELEASE_FETCH="$(grep -n 'scripts/release.sh" fetch' "${ROOT_DIR}/infinibay-init.sh" | head -n1 | cut -d: -f1)"
if (( LINE_STEP1 < LINE_ADMIN_RAND && LINE_STEP1 < LINE_RELEASE_FETCH )); then
  pass "infinibay-init.sh runs Step 1 prerequisite checks before openssl rand and release.sh fetch"
else
  fail "infinibay-init.sh ordering bug (step1=${LINE_STEP1}, rand=${LINE_ADMIN_RAND}, fetch=${LINE_RELEASE_FETCH})"
fi

# Verify bind-mount dir creation & prebuilt fetch occur BEFORE HA_MODE branch
LINE_MKDIR_BIND="$(grep -n 'helios/target/windows-guest-bundle' "${ROOT_DIR}/infinibay-init.sh" | head -n1 | cut -d: -f1)"
LINE_PREBUILT_FETCH="$(grep -n 'PREBUILT_STAMP_FILE=' "${ROOT_DIR}/infinibay-init.sh" | head -n1 | cut -d: -f1)"
LINE_HA_BRANCH="$(grep -n '# HA Deployment Branch' "${ROOT_DIR}/infinibay-init.sh" | head -n1 | cut -d: -f1)"
if (( LINE_MKDIR_BIND < LINE_HA_BRANCH && LINE_PREBUILT_FETCH < LINE_HA_BRANCH )); then
  pass "infinibay-init.sh runs bind-mount dirs + prebuilt fetch before HA branch"
else
  fail "infinibay-init.sh HA ordering bug (mkdir=${LINE_MKDIR_BIND}, prebuilt=${LINE_PREBUILT_FETCH}, ha=${LINE_HA_BRANCH})"
fi

# Test write_env_key_literal backslash/special character handling directly
AWK_TEST_ENV="${TMP_ROOT}/awk-test.env"
touch "$AWK_TEST_ENV"
bash -c '
  set -euo pipefail
  ENV_FILE="'"$AWK_TEST_ENV"'"
  eval "$(awk "/^write_env_key_literal\(\)/,/^}/" "'"${ROOT_DIR}/infinibay-init.sh"'")"
  write_env_key_literal "SPECIAL_VAL" '\''a\nb\tc\\d&e$1'\''
'
ACTUAL_SPECIAL="$(cut -d= -f2- < "$AWK_TEST_ENV")"
assert_eq "write_env_key_literal preserves backslashes & special chars literally" 'a\nb\tc\\d&e$1' "$ACTUAL_SPECIAL"

# Test distro package mapping functions (apt fallback, dnf fallback, pacman -S)
PKG_LOG="${TMP_ROOT}/pkg.log"
bash -c '
  set -euo pipefail
  AUTO_YES=true
  APT_UPDATED=false
  PKG_LOG="'"$PKG_LOG"'"
  warn() { :; }
  confirm_prompt() { return 0; }
  run_root() {
    echo "$*" >> "$PKG_LOG"
    # Simulate missing docker-compose-plugin on Ubuntu/Debian & missing docker-ce on Fedora
    if [[ "$*" == *"docker-compose-plugin"* || "$*" == *"docker-ce"* ]]; then
      return 1
    fi
    return 0
  }
  eval "$(awk "/^install_docker_engine\(\)/,/^}/" "'"${ROOT_DIR}/infinibay-init.sh"'")"
  eval "$(awk "/^install_docker_compose_v2\(\)/,/^}/" "'"${ROOT_DIR}/infinibay-init.sh"'")"

  PKG_MANAGER=apt
  install_docker_compose_v2
  PKG_MANAGER=dnf
  install_docker_engine
  install_docker_compose_v2
  PKG_MANAGER=pacman
  install_docker_engine
  install_docker_compose_v2
'
PKG_LOG_CONTENT="$(cat "$PKG_LOG")"
assert_contains "distro pkg (apt): tries docker-compose-plugin first" "apt-get install -y docker-compose-plugin" "$PKG_LOG_CONTENT"
assert_contains "distro pkg (apt): falls back to docker-compose-v2 docker-buildx" "apt-get install -y docker-compose-v2 docker-buildx" "$PKG_LOG_CONTENT"
assert_contains "distro pkg (dnf): tries docker-ce first" "dnf install -y docker-ce docker-ce-cli containerd.io" "$PKG_LOG_CONTENT"
assert_contains "distro pkg (dnf): falls back to moby-engine" "dnf install -y moby-engine" "$PKG_LOG_CONTENT"
assert_contains "distro pkg (dnf): compose falls back to moby-engine docker-compose" "dnf install -y moby-engine docker-compose" "$PKG_LOG_CONTENT"
assert_contains "distro pkg (pacman): uses -S --noconfirm --needed docker docker-compose docker-buildx" "pacman -S --noconfirm --needed docker docker-compose docker-buildx" "$PKG_LOG_CONTENT"
assert_not_contains "distro pkg (pacman): never runs -Sy" "pacman -Sy" "$PKG_LOG_CONTENT"

echo "==> 6. Mocked end-to-end runs of infinibay-init.sh (single-node, sudo docker seed, port shift, upgrade stamp, HA)"
setup_init_sandbox() {
  local dir="$1"
  mkdir -p "$dir/scripts" "$dir/backend" "$dir/frontend" "$dir/core" "$dir/ha" "$dir/infinigpu/scripts" "$dir/bin"
  cp "${ROOT_DIR}/infinibay-init.sh" "$dir/"
  cp "${ROOT_DIR}/.env.example" "$dir/"
  cp "${ROOT_DIR}/VERSION" "$dir/"
  cp "${ROOT_DIR}/docker-compose.yml" "$dir/"
  cp "${ROOT_DIR}/docker-compose.gpu.yml" "$dir/"
  cp "${ROOT_DIR}/docker-compose.dev.yml" "$dir/"
  cp "${ROOT_DIR}/docker-compose.compute.yml" "$dir/"
  cp "${ROOT_DIR}/docker-compose.ha.yml" "$dir/"
  cp "${ROOT_DIR}/ha/docker-compose.compute-gpu.yml" "$dir/ha/"
  cp "${ROOT_DIR}/ha/docker-compose.witness.yml" "$dir/ha/"
  cp "${ROOT_DIR}/scripts/generate-gpu-overlay.sh" "$dir/scripts/"
  chmod +x "$dir/infinibay-init.sh" "$dir/scripts/generate-gpu-overlay.sh"

  # Fake prebuilt files so non-upgrade runs don't hit network unless expected
  mkdir -p "$dir/agent/prebuilt/binaries/linux" "$dir/agent/prebuilt/install" "$dir/hyperion/build" "$dir/helios/target/windows-guest-bundle/linux" "$dir/infinigpu/prebuilt"
  printf '#!/bin/sh\nexit 0\n' > "$dir/agent/prebuilt/binaries/linux/infinibay-agent"
  printf '#!/bin/sh\nexit 0\n' > "$dir/agent/prebuilt/install/install-linux.sh"
  printf '#!/bin/sh\nexit 0\n' > "$dir/hyperion/build/hyperion"
  printf '#!/bin/sh\nexit 0\n' > "$dir/infinigpu/prebuilt/infinigpu-diag"
  touch "$dir/helios/target/windows-guest-bundle/linux/helios-guest-linux.tar.gz"
  chmod +x "$dir/agent/prebuilt/binaries/linux/infinibay-agent" "$dir/hyperion/build/hyperion" "$dir/infinigpu/prebuilt/infinigpu-diag"
  cp "${ROOT_DIR}/VERSION" "$dir/.prebuilt-version"

  # Mock stage-nvidia-egl.sh
  cat > "$dir/infinigpu/scripts/stage-nvidia-egl.sh" <<'EOF'
#!/usr/bin/env bash
mkdir -p "$(dirname "$0")/../runtime/nvidia-egl"
touch "$(dirname "$0")/../runtime/nvidia-egl/libcuda.so.1"
EOF
  chmod +x "$dir/infinigpu/scripts/stage-nvidia-egl.sh"

  # Mock sudo that STRIPS non-standard host env vars (simulating sudoers env_reset!)
  cat > "$dir/bin/sudo" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-n" ]]; then
  shift
fi
exec env -i PATH="$PATH" HOME="${HOME:-/tmp}" MOCK_LOG="${MOCK_LOG:-}" MOCK_DOCKER_NEEDS_SUDO="${MOCK_DOCKER_NEEDS_SUDO:-0}" MOCK_ETCD_FAIL="${MOCK_ETCD_FAIL:-0}" MOCK_VIA_SUDO=1 "$@"
EOF
  chmod +x "$dir/bin/sudo"

  # Mock docker that records every invocation and simulates sudo-required mode
  cat > "$dir/bin/docker" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--version" ]]; then
  echo "Docker version 27.0.0-mock"
  exit 0
fi
if [[ "${1:-}" == "info" ]]; then
  if [[ "${MOCK_DOCKER_NEEDS_SUDO:-0}" == "1" && "${MOCK_VIA_SUDO:-0}" != "1" ]]; then
    exit 1
  fi
  exit 0
fi
if [[ "${1:-}" == "compose" && "${2:-}" == "version" ]]; then
  echo "v2.29.0-mock"
  exit 0
fi
if [[ "${1:-}" == "ps" || "${1:-}" == "volume" ]]; then
  exit 0
fi
echo "DOCKER(sudo=${MOCK_VIA_SUDO:-0}): $*" >> "${MOCK_LOG}"
if [[ "${1:-}" == "run" && "$*" == *"etcdctl"* ]]; then
  if [[ "${MOCK_ETCD_FAIL:-0}" == "1" ]]; then
    echo "Error: member already exists"
    exit 1
  fi
  echo 'ETCD_INITIAL_CLUSTER="node1=http://10.0.0.10:2380,node2=http://10.0.0.11:2380"'
  exit 0
fi
if [[ "${1:-}" == "compose" && "$*" == *"PrismaClient"* ]]; then
  echo "0"
  exit 0
fi
if [[ "${1:-}" == "compose" && "$*" == *"npm run seed"* ]]; then
  echo "SEED_CMD(sudo=${MOCK_VIA_SUDO:-0}): $*" >> "${MOCK_LOG}"
  exit 0
fi
exit 0
EOF
  chmod +x "$dir/bin/docker"

  # Mock ss to simulate busy ports listed in MOCK_BUSY_PORTS (comma-delimited)
  cat > "$dir/bin/ss" <<'EOF'
#!/usr/bin/env bash
for p in ${MOCK_BUSY_PORTS//,/ }; do
  if [[ "$*" == *":${p}"* ]]; then
    echo "LISTEN 0 128 0.0.0.0:${p} 0.0.0.0:*"
    exit 0
  fi
done
exit 0
EOF
  chmod +x "$dir/bin/ss"

  # Mock curl to track prebuilt bundle downloads and return valid empty tar.gz (or fail when MOCK_CURL_FAIL=1)
  cat > "$dir/bin/curl" <<'EOF'
#!/usr/bin/env bash
echo "CURL: $*" >> "${MOCK_LOG}"
if [[ "${MOCK_CURL_FAIL:-0}" == "1" ]]; then
  exit 22
fi
out=""
prev=""
for a in "$@"; do
  if [[ "$prev" == "-o" ]]; then
    out="$a"
  fi
  prev="$a"
done
if [[ -n "$out" ]]; then
  tar -czf "$out" -T /dev/null
fi
exit 0
EOF
  chmod +x "$dir/bin/curl"

  # Mock modprobe to avoid touching host kernel
  cat > "$dir/bin/modprobe" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$dir/bin/modprobe"
}

# 6a. Single-node --prod --no-gpu -y with UNSET USER, sudo-required docker, and busy 8080/3000 ports
SB1="${TMP_ROOT}/sb-single"
setup_init_sandbox "$SB1"
MOCK_LOG1="${SB1}/mock.log"
touch "$MOCK_LOG1"
if env -u USER \
  PATH="${SB1}/bin:/usr/bin:/bin" \
  MOCK_LOG="$MOCK_LOG1" \
  MOCK_DOCKER_NEEDS_SUDO=1 \
  MOCK_BUSY_PORTS="8080,3000" \
  SKIP_VIRTIO_DOWNLOAD=true \
  "${SB1}/infinibay-init.sh" --prod --no-gpu --no-build --no-preflight -y </dev/null >/dev/null 2>&1; then
  pass "infinibay-init.sh --prod --no-gpu -y succeeded with unset USER and sudo docker"
else
  fail "infinibay-init.sh --prod --no-gpu -y failed with unset USER and sudo docker"
fi

ENV1="$(cat "${SB1}/.env")"
LOG1="$(cat "$MOCK_LOG1")"
assert_contains "port shift: PROXY_HTTP_PORT moved to 8081" "PROXY_HTTP_PORT=8081" "$ENV1"
assert_contains "port shift: FRONTEND_PORT moved to 3001" "FRONTEND_PORT=3001" "$ENV1"
assert_contains "port shift: ALLOWED_ORIGINS includes http://localhost:3001" "http://localhost:3001" "$ENV1"
assert_contains "port shift: ALLOWED_ORIGINS includes http://localhost:8081" "http://localhost:8081" "$ENV1"
assert_contains "port shift: FRONTEND_URL reflects resolved PROXY_HTTP_PORT 8081" "FRONTEND_URL=http://localhost:8081" "$ENV1"
assert_contains "--no-gpu sets INFINIGPU_ENABLED=false" "INFINIGPU_ENABLED=false" "$ENV1"
assert_contains "--no-gpu sets INFINIGPU_HELIOS_ENABLED=false" "INFINIGPU_HELIOS_ENABLED=false" "$ENV1"
assert_contains "up -d includes --remove-orphans" "up -d --remove-orphans" "$LOG1"
assert_contains "sudo docker seed passes -e SKIP_ADMIN_SEED=1 inline" "SEED_CMD(sudo=1):" "$LOG1"
assert_contains "sudo docker seed inline flag exact" "-e SKIP_ADMIN_SEED=1" "$LOG1"
assert_not_contains "fresh matching .prebuilt-version skips redundant prebuilt curl" "prebuilt-linux" "$LOG1"

if [[ -c /dev/vhost-vsock || -c /dev/vhost-net ]]; then
  if [[ -f "${SB1}/docker-compose.host.local.yml" ]]; then
    pass "non-GPU mode generates docker-compose.host.local.yml when vhost devices exist"
  else
    fail "non-GPU mode failed to generate docker-compose.host.local.yml"
  fi
  assert_contains "non-GPU COMPOSE_FILE includes docker-compose.host.local.yml" "docker-compose.host.local.yml" "$ENV1"
  if run_compose_cfg docker compose --env-file /dev/null -f "${ROOT_DIR}/docker-compose.yml" -f "${SB1}/docker-compose.host.local.yml" config --quiet; then
    pass "compose config: prod + docker-compose.host.local.yml"
  else
    fail "compose config: prod + docker-compose.host.local.yml"
  fi
else
  pass "host has no /dev/vhost-* devices; non-GPU skipped docker-compose.host.local.yml cleanly"
fi

# 6b. Existing .env port shift (ALLOWED_ORIGINS & FRONTEND_URL already populated with old ports 8080/3000)
SB1B="${TMP_ROOT}/sb-port-existing"
setup_init_sandbox "$SB1B"
MOCK_LOG1B="${SB1B}/mock.log"
touch "$MOCK_LOG1B"
cat > "${SB1B}/.env" <<'EOF'
DB_PASSWORD=already
TOKENKEY=already
IDENTITY_SECRET_KEY=already
INFINIBAY_AGENT_HMAC_SECRET=already
PROXY_HTTP_PORT=8080
FRONTEND_PORT=3000
ALLOWED_ORIGINS=https://custom.example.com,http://localhost:3000,http://localhost:8080
FRONTEND_URL=http://localhost:8080
EOF
env PATH="${SB1B}/bin:/usr/bin:/bin" MOCK_LOG="$MOCK_LOG1B" MOCK_BUSY_PORTS="8080,3000" SKIP_VIRTIO_DOWNLOAD=true \
  "${SB1B}/infinibay-init.sh" --prod --no-gpu --no-build --no-preflight -y </dev/null >/dev/null 2>&1
ENV1B="$(cat "${SB1B}/.env")"
assert_contains "existing .env port shift preserves custom origin" "https://custom.example.com" "$ENV1B"
assert_contains "existing .env port shift appends http://localhost:3001" "http://localhost:3001" "$ENV1B"
assert_contains "existing .env port shift appends http://localhost:8081" "http://localhost:8081" "$ENV1B"
assert_contains "existing .env port shift updates FRONTEND_URL to 8081" "FRONTEND_URL=http://localhost:8081" "$ENV1B"

# 6c. Explicit admin seed under sudo docker + --upgrade re-fetching prebuilt bundle
SB2="${TMP_ROOT}/sb-admin-upgrade"
setup_init_sandbox "$SB2"
MOCK_LOG2="${SB2}/mock.log"
touch "$MOCK_LOG2"
echo "0.0.1" > "${SB2}/.prebuilt-version"
env PATH="${SB2}/bin:/usr/bin:/bin" MOCK_LOG="$MOCK_LOG2" MOCK_DOCKER_NEEDS_SUDO=1 SKIP_VIRTIO_DOWNLOAD=true \
  "${SB2}/infinibay-init.sh" --upgrade --no-gpu --no-build --no-preflight -y \
  --admin-email ops@example.com --admin-password SuperSecret123 --admin-first-name Ops --admin-last-name Lead </dev/null >/dev/null 2>&1
LOG2="$(cat "$MOCK_LOG2")"
assert_contains "sudo docker explicit seed passes DEFAULT_ADMIN_EMAIL inline" "-e DEFAULT_ADMIN_EMAIL=ops@example.com" "$LOG2"
assert_contains "sudo docker explicit seed passes DEFAULT_ADMIN_PASSWORD inline" "-e DEFAULT_ADMIN_PASSWORD=SuperSecret123" "$LOG2"
assert_contains "sudo docker explicit seed passes DEFAULT_ADMIN_FIRST_NAME inline" "-e DEFAULT_ADMIN_FIRST_NAME=Ops" "$LOG2"
assert_contains "sudo docker explicit seed passes DEFAULT_ADMIN_LAST_NAME inline" "-e DEFAULT_ADMIN_LAST_NAME=Lead" "$LOG2"
assert_contains "sudo docker explicit seed passes ALLOW_WEAK_ADMIN_PASSWORD inline" "-e ALLOW_WEAK_ADMIN_PASSWORD=0" "$LOG2"
assert_contains "--upgrade / stale .prebuilt-version fetches prebuilt bundle" "prebuilt-linux" "$LOG2"
EXPECTED_VER="$(tr -d '[:space:]' < "${ROOT_DIR}/VERSION")"
ACTUAL_STAMP="$(tr -d '[:space:]' < "${SB2}/.prebuilt-version")"
assert_eq ".prebuilt-version updated to VERSION after fetch" "$EXPECTED_VER" "$ACTUAL_STAMP"

# 6c2. Prebuilt 404 with missing native binaries falls back automatically to scripts/build-from-source.sh --all
SB2B="${TMP_ROOT}/sb-source-fallback"
setup_init_sandbox "$SB2B"
MOCK_LOG2B="${SB2B}/mock.log"
touch "$MOCK_LOG2B"
rm -f "${SB2B}/hyperion/build/hyperion" "${SB2B}/.prebuilt-version"
mkdir -p "${SB2B}/scripts"
cat > "${SB2B}/scripts/build-from-source.sh" <<'EOF'
#!/usr/bin/env bash
echo "BUILD_FROM_SOURCE: $*" >> "${MOCK_LOG}"
mkdir -p "$(dirname "$0")/../hyperion/build"
printf '#!/bin/sh\nexit 0\n' > "$(dirname "$0")/../hyperion/build/hyperion"
chmod +x "$(dirname "$0")/../hyperion/build/hyperion"
exit 0
EOF
chmod +x "${SB2B}/scripts/build-from-source.sh"
env PATH="${SB2B}/bin:/usr/bin:/bin" MOCK_LOG="$MOCK_LOG2B" MOCK_CURL_FAIL=1 SKIP_VIRTIO_DOWNLOAD=true \
  "${SB2B}/infinibay-init.sh" --prod --no-gpu --no-build --no-preflight -y </dev/null >/dev/null 2>&1
LOG2B="$(cat "$MOCK_LOG2B")"
ENV2B="$(cat "${SB2B}/.env")"
assert_contains "prebuilt 404 triggers automatic build-from-source.sh --all fallback" "BUILD_FROM_SOURCE: --all" "$LOG2B"
assert_contains "source-build fallback enables INFINIBAY_HYPERVISOR=hyperion" "INFINIBAY_HYPERVISOR=hyperion" "$ENV2B"
assert_eq "source-build fallback stamps .prebuilt-version" "$EXPECTED_VER" "$(tr -d '[:space:]' < "${SB2B}/.prebuilt-version")"

# 6d. HA --init + --gpu (if /dev/dri exists) + DB seed + pre-HA dirs + compute-agent GPU overlay
SB_HA="${TMP_ROOT}/sb-ha"
setup_init_sandbox "$SB_HA"
rm -rf "${SB_HA}/helios/target/windows-guest-bundle"
HA_NFS="${TMP_ROOT}/ha-nfs"
mkdir -p "$HA_NFS"
MOCK_LOG_HA="${SB_HA}/mock.log"
touch "$MOCK_LOG_HA"

HA_GPU_FLAG="--no-gpu"
if [[ -d /dev/dri ]]; then
  HA_GPU_FLAG="--gpu"
fi

if env PATH="${SB_HA}/bin:/usr/bin:/bin" MOCK_LOG="$MOCK_LOG_HA" MOCK_DOCKER_NEEDS_SUDO=1 \
  "${SB_HA}/infinibay-init.sh" --ha --init --vip 10.0.10.50 --interface lo --node-ip 10.0.10.11 \
  --shared-storage "$HA_NFS" "$HA_GPU_FLAG" --no-build -y </dev/null >/dev/null 2>&1; then
  pass "infinibay-init.sh --ha --init (${HA_GPU_FLAG}) succeeded"
else
  fail "infinibay-init.sh --ha --init (${HA_GPU_FLAG}) failed"
fi

LOG_HA="$(cat "$MOCK_LOG_HA")"
ENV_HA="$(cat "${SB_HA}/.env")"
if [[ -d "${SB_HA}/helios/target/windows-guest-bundle" && -d "${SB_HA}/agent/prebuilt" && -d "${SB_HA}/hyperion/build" && -d "${SB_HA}/infinigpu/prebuilt" ]]; then
  pass "HA --init created bind-mount dirs before HA branch"
else
  fail "HA --init missing bind-mount dirs"
fi
assert_contains "HA --init runs up -d --remove-orphans" "up -d --remove-orphans" "$LOG_HA"
assert_contains "HA --init runs DB seed with inline -e SKIP_ADMIN_SEED=1" "-e SKIP_ADMIN_SEED=1" "$LOG_HA"
if [[ "$HA_GPU_FLAG" == "--gpu" ]]; then
  assert_contains "HA --init --gpu appends docker-compose.gpu.local.yml to COMPOSE_FILE" "docker-compose.gpu.local.yml" "$ENV_HA"
  assert_file_contains "HA --init --gpu generated compute-agent overlay" '^  compute-agent:$' "${SB_HA}/docker-compose.gpu.local.yml"
fi

# 6e. HA --join --role control-plane with failing etcdctl member add (tests ADD_OUT set -u safety)
HA_TOK="$(grep -E '^INFINIBAY_CLUSTER_TOKEN=' "${SB_HA}/.env" | cut -d= -f2-)"
SB_HA_JOIN="${TMP_ROOT}/sb-ha-join"
setup_init_sandbox "$SB_HA_JOIN"
MOCK_LOG_HA_JOIN="${SB_HA_JOIN}/mock.log"
touch "$MOCK_LOG_HA_JOIN"
if env PATH="${SB_HA_JOIN}/bin:/usr/bin:/bin" MOCK_LOG="$MOCK_LOG_HA_JOIN" MOCK_ETCD_FAIL=1 \
  "${SB_HA_JOIN}/infinibay-init.sh" --ha --join 10.0.10.50 --role control-plane --interface lo --node-ip 10.0.10.12 \
  --shared-storage "$HA_NFS" --token "$HA_TOK" --no-gpu --no-build -y </dev/null >/dev/null 2>&1; then
  pass "HA --join control-plane survived etcdctl failure under set -u (ADD_OUT initialized)"
else
  fail "HA --join control-plane crashed on etcdctl failure (ADD_OUT unbound)"
fi

# 6f. HA --join --role compute --gpu (when /dev/dri exists) generates backend GPU overlay
if [[ -d /dev/dri ]]; then
  SB_HA_COMP="${TMP_ROOT}/sb-ha-compute"
  setup_init_sandbox "$SB_HA_COMP"
  MOCK_LOG_HA_COMP="${SB_HA_COMP}/mock.log"
  touch "$MOCK_LOG_HA_COMP"
  if env PATH="${SB_HA_COMP}/bin:/usr/bin:/bin" MOCK_LOG="$MOCK_LOG_HA_COMP" \
    "${SB_HA_COMP}/infinibay-init.sh" --ha --join 10.0.10.50 --role compute --node-ip 10.0.10.13 \
    --shared-storage "$HA_NFS" --token "$HA_TOK" --gpu --no-build -y </dev/null >/dev/null 2>&1; then
    pass "HA --join compute --gpu succeeded"
  else
    fail "HA --join compute --gpu failed"
  fi
  ENV_HA_COMP="$(cat "${SB_HA_COMP}/.env")"
  assert_contains "HA --join compute --gpu appends docker-compose.gpu.local.yml to COMPOSE_FILE" "docker-compose.gpu.local.yml" "$ENV_HA_COMP"
  assert_file_contains "HA --join compute --gpu generated backend overlay" '^  backend:$' "${SB_HA_COMP}/docker-compose.gpu.local.yml"
fi

echo "==> 7. dev.sh custom FRONTEND_PORT / BACKEND_PORT URL printing"
SB_DEV="${TMP_ROOT}/sb-dev"
mkdir -p "$SB_DEV/bin"
cp "${ROOT_DIR}/dev.sh" "$SB_DEV/"
chmod +x "$SB_DEV/dev.sh"
cat > "$SB_DEV/.env" <<'EOF'
DB_PASSWORD=test
TOKENKEY=test
INFINIBAY_AGENT_HMAC_SECRET=test
INFINIGPU_ENABLED=false
FRONTEND_PORT=3111
BACKEND_PORT=4222
EOF
cat > "$SB_DEV/bin/docker" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$SB_DEV/bin/docker"
DEV_START_OUT="$(env PATH="${SB_DEV}/bin:/usr/bin:/bin" "${SB_DEV}/dev.sh" start)"
assert_contains "dev.sh prints custom FRONTEND_PORT (3111)" "http://localhost:3111" "$DEV_START_OUT"
assert_contains "dev.sh prints custom BACKEND_PORT (4222)" "http://localhost:4222/graphql" "$DEV_START_OUT"

echo ""
echo "================================================================="
echo "Regression Test Summary: ${PASS_COUNT} passed, ${FAIL_COUNT} failed"
echo "================================================================="
if [[ "$FAIL_COUNT" -ne 0 ]]; then
  exit 1
fi
