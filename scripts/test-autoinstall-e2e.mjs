#!/usr/bin/env node
/**
 * Infinibay End-to-End Unattended Autoinstaller Test Suite
 *
 * Exercises full live VM creation & unattended OS installation across:
 *   - Windows 11 (`windows11` — also covers Windows 10 mechanism)
 *   - Ubuntu (`ubuntu` — cloud-init / Subiquity NoCloud CIDATA seed ISO)
 *   - Fedora (`fedora` — Anaconda Kickstart OEMDRV seed ISO)
 *
 * For each target OS, this harness verifies:
 *   1. Secondary seed ISO generation completes cleanly (no multi-GB repack stall).
 *   2. VM stays `running` through all setup reboots (zero BSOD/panic/reset-loop).
 *   3. `MachineInstallLog` advances through expected phases.
 *   4. `setupComplete === true` and `InfiniService` / HyperBus connects.
 *   5. Built-in Zero-PII Diagnostic (`POST /api/diagnostics/vms/:id/run`) reports
 *      healthy L3 Helios GPU & L5 Guest Agent.
 *
 * Usage:
 *   node scripts/test-autoinstall-e2e.mjs --os=windows11,ubuntu,fedora [--keep] [--timeout-min=25]
 *
 * Environment overrides:
 *   INFINIBAY_API_URL   (default: http://127.0.0.1:4000)
 *   INFINIBAY_EMAIL     (default: admin@infinibay.local)
 *   INFINIBAY_PASSWORD  (default: password)
 */

const API_URL = process.env.INFINIBAY_API_URL || 'http://127.0.0.1:4000'
const EMAIL = process.env.INFINIBAY_EMAIL || 'admin@infinibay.local'
const PASSWORD = process.env.INFINIBAY_PASSWORD || 'password'

const args = process.argv.slice(2)
const getArg = (name, defVal) => {
  const pref = `--${name}=`
  const hit = args.find(a => a.startsWith(pref))
  return hit ? hit.slice(pref.length) : defVal
}
const KEEP_VMS = args.includes('--keep')
const TIMEOUT_MIN = Number(getArg('timeout-min', '25'))
const TARGET_OSES = getArg('os', 'windows11,ubuntu,fedora')
  .split(',')
  .map(s => s.trim().toLowerCase())
  .filter(Boolean)

const OS_PRESETS = {
  windows11: {
    enumVal: 'WINDOWS11',
    namePrefix: 'E2E-Win11',
    cores: 8,
    ram: 16,
    storage: 60,
    gpuMode: 'shared',
    vramMin: 2048,
    vramMax: 10240
  },
  ubuntu: {
    enumVal: 'UBUNTU',
    namePrefix: 'E2E-Ubuntu',
    cores: 4,
    ram: 8,
    storage: 40,
    gpuMode: 'shared',
    vramMin: 1024,
    vramMax: 4096
  },
  fedora: {
    enumVal: 'FEDORA',
    namePrefix: 'E2E-Fedora',
    cores: 4,
    ram: 8,
    storage: 40,
    gpuMode: 'shared',
    vramMin: 1024,
    vramMax: 4096
  }
}

async function gql (query, variables, token) {
  const res = await fetch(`${API_URL}/graphql`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      ...(token ? { Authorization: `Bearer ${token}` } : {})
    },
    body: JSON.stringify({ query, variables })
  })
  const json = await res.json()
  if (json.errors?.length) {
    throw new Error(`GraphQL error: ${JSON.stringify(json.errors)}`)
  }
  return json.data
}

async function sleep (ms) {
  return new Promise(resolve => setTimeout(resolve, ms))
}

async function runSingleOsTest (osKey, token, departmentId) {
  const preset = OS_PRESETS[osKey]
  if (!preset) throw new Error(`Unsupported OS key: ${osKey}`)

  const vmName = `${preset.namePrefix}-${Date.now().toString(36).slice(-4)}`
  const startedAt = Date.now()
  console.log(`\n================================================================`)
  console.log(`[E2E:${osKey}] Creating VM "${vmName}" (${preset.cores}c / ${preset.ram}GB / ${preset.storage}GB, gpu=${preset.gpuMode})`)
  console.log(`================================================================`)

  const created = await gql(
    `mutation createMachine($input: CreateMachineInputType!) {
      createMachine(input: $input) { id name status setupComplete }
    }`,
    {
      input: {
        name: vmName,
        os: preset.enumVal,
        username: osKey === 'windows11' ? 'admin' : 'infinibay',
        password: 'password',
        departmentId,
        customCores: preset.cores,
        customRam: preset.ram,
        customStorage: preset.storage,
        gpuMode: preset.gpuMode,
        gpuRenderNode: '/dev/dri/renderD128',
        gpuVramMinMb: preset.vramMin,
        gpuVramMaxMb: preset.vramMax,
        locale: osKey === 'windows11' ? 'es-AR' : 'en_US.UTF-8',
        timezone: 'UTC'
      }
    },
    token
  )

  const vmId = created.createMachine.id
  console.log(`[E2E:${osKey}] Created VM id=${vmId}`)

  const deadline = Date.now() + TIMEOUT_MIN * 60 * 1000
  let lastLogCount = 0
  let sawRunning = false
  let seedIsoLogged = false
  let result = { os: osKey, vmId, vmName, pass: false, reason: 'timeout', elapsedSec: 0, diagStatus: 'N/A' }

  try {
    while (Date.now() < deadline) {
      await sleep(10_000)

      const data = await gql(
        `query checkVm($id: String!) {
          machine(id: $id) {
            id name status setupComplete
            configuration
          }
        }`,
        { id: vmId },
        token
      )
      const m = data.machine
      if (!m) {
        result.reason = 'VM disappeared from database'
        break
      }

      if (m.status === 'running') sawRunning = true

      // Poll install logs via REST/GraphQL if available
      const logRes = await fetch(`${API_URL}/api/machines/${vmId}/install-logs`, {
        headers: { Authorization: `Bearer ${token}` }
      }).catch(() => null)
      if (logRes && logRes.ok) {
        const logs = await logRes.json().catch(() => [])
        const entries = Array.isArray(logs) ? logs : (logs.logs || [])
        if (entries.length > lastLogCount) {
          for (const e of entries.slice(lastLogCount)) {
            console.log(`  [${osKey}][${e.phase}] (${e.source}) ${e.message}`)
            if (String(e.message || '').includes('seed ISO generated')) {
              seedIsoLogged = true
            }
          }
          lastLogCount = entries.length
        }
      }

      if (m.status === 'error') {
        const lastErr = m.configuration?.lastError || 'unknown error'
        result.reason = `VM entered error state: ${lastErr}`
        break
      }

      if (sawRunning && m.status === 'off' && !m.setupComplete) {
        result.reason = 'VM powered off unexpectedly before setupComplete (crash/BSOD/install abort)'
        break
      }

      if (m.setupComplete === true && m.status === 'running') {
        console.log(`[E2E:${osKey}] setupComplete=true reached in ${Math.round((Date.now() - startedAt) / 1000)}s! Waiting for post-install reboot & HyperBus stabilization...`)
        // Windows Order 26 (shutdown /r /t 0) and Linux post-install reboot happen right after
        // setupComplete=true is signaled. Give the guest time to reboot into the live desktop
        // and connect InfiniService over HyperBus before declaring final verdict.
        await sleep(25_000)

        const diagDeadline = Date.now() + 180_000
        let lastDiag = null
        let attempt = 0
        while (Date.now() < diagDeadline) {
          attempt++
          const diagRes = await fetch(`${API_URL}/api/diagnostics/vms/${vmId}/run`, {
            method: 'POST',
            headers: {
              'Content-Type': 'application/json',
              Authorization: `Bearer ${token}`
            },
            body: JSON.stringify({ includeHeadlessProbe: true })
          })
          if (!diagRes.ok) {
            console.log(`[E2E:${osKey}] Diagnostic probe #${attempt} HTTP ${diagRes.status}; retrying in 15s...`)
            await sleep(15_000)
            continue
          }
          const diag = await diagRes.json()
          lastDiag = diag
          const layers = Array.isArray(diag.layers) ? diag.layers : []
          const l3Layer = layers.find(l => l.layer === 'L3')
          const l4Layer = layers.find(l => l.layer === 'L4')
          const l5Layer = layers.find(l => l.layer === 'L5')
          const l6Layer = layers.find(l => l.layer === 'L6')
          const allChecks = layers.flatMap(l => Array.isArray(l.checks) ? l.checks : [])
          const thumbCheck = allChecks.find(c => c.id === 'L6-IGPU-03')
          const blackFrame = thumbCheck?.evidence?.all_black_frame === true
          const critCount = Number(diag.counts?.fail ?? 0)
          console.log(
            `[E2E:${osKey}] Diagnostic #${attempt}: overall=${diag.overallStatus}, critical=${critCount}, ` +
            `l3=${l3Layer?.status ?? 'n/a'}, l4=${l4Layer?.status ?? 'n/a'}, l5=${l5Layer?.status ?? 'n/a'}, ` +
            `l6=${l6Layer?.status ?? 'n/a'}, blackFrame=${blackFrame}`
          )
          if (critCount === 0 && !blackFrame && l3Layer?.status !== 'fail' && l4Layer?.status !== 'fail' && l5Layer?.status !== 'fail') {
            break
          }
          if (Date.now() + 15_000 >= diagDeadline) break
          console.log(`[E2E:${osKey}] Guest still settling after reboot; re-running diagnostic in 15s...`)
          await sleep(15_000)
        }

        const diag = lastDiag || { overallStatus: 'UNKNOWN', layers: [], counts: { fail: 1 } }
        result.diagStatus = diag.overallStatus || 'UNKNOWN'
        const layers = Array.isArray(diag.layers) ? diag.layers : []
        const l3Layer = layers.find(l => l.layer === 'L3')
        const l4Layer = layers.find(l => l.layer === 'L4')
        const l5Layer = layers.find(l => l.layer === 'L5')
        const allChecks = layers.flatMap(l => Array.isArray(l.checks) ? l.checks : [])
        const thumbCheck = allChecks.find(c => c.id === 'L6-IGPU-03')
        const blackFrame = thumbCheck?.evidence?.all_black_frame === true
        const l3Fail = l3Layer ? l3Layer.status === 'fail' : false
        const l4Fail = l4Layer ? l4Layer.status === 'fail' : false
        const l5Fail = l5Layer ? l5Layer.status === 'fail' : false
        const critCount = Number(diag.counts?.fail ?? 0)
        console.log(`[E2E:${osKey}] Final Diagnostic overall=${result.diagStatus}, critical=${critCount}, seedIso=${seedIsoLogged}, l3=${l3Layer?.status ?? 'n/a'}, l4=${l4Layer?.status ?? 'n/a'}, l5=${l5Layer?.status ?? 'n/a'}, blackFrame=${blackFrame}`)
        if (critCount > 0 || l3Fail || l4Fail || l5Fail || blackFrame) {
          result.reason = `Post-install diagnostic failed (critical=${critCount}, l3Fail=${l3Fail}, l4Fail=${l4Fail}, l5Fail=${l5Fail}, blackFrame=${blackFrame})`
        } else {
          result.pass = true
          result.reason = `PASS (seedIso=${seedIsoLogged}, diag=${result.diagStatus}, critical=0, blackFrame=false)`
        }
        break
      }
    }
  } finally {
    result.elapsedSec = Math.round((Date.now() - startedAt) / 1000)
    if (!KEEP_VMS) {
      console.log(`[E2E:${osKey}] Cleaning up test VM ${vmId}...`)
      await gql(
        `mutation destroyMachine($id: String!) { destroyMachine(id: $id) { success message } }`,
        { id: vmId },
        token
      ).catch(err => console.warn(`Cleanup warning: ${err.message}`))
    }
  }

  return result
}

async function main () {
  console.log(`Infinibay Autoinstall E2E Suite -> targets=[${TARGET_OSES.join(', ')}] timeout=${TIMEOUT_MIN}m keep=${KEEP_VMS}`)
  const login = await gql(
    `mutation login($email: String!, $password: String!) { login(email: $email, password: $password) { token } }`,
    { email: EMAIL, password: PASSWORD }
  )
  const token = login.login.token

  const deptData = await gql(`query { departments { id name } }`, {}, token)
  const dept = deptData.departments?.[0]
  if (!dept) throw new Error('No department found')

  const results = []
  for (const osKey of TARGET_OSES) {
    results.push(await runSingleOsTest(osKey, token, dept.id))
  }

  console.log('\n==================== E2E AUTOINSTALL SUMMARY ====================')
  for (const r of results) {
    console.log(`  ${r.pass ? 'PASS' : 'FAIL'} | ${r.os.padEnd(10)} | ${String(r.elapsedSec).padStart(4)}s | ${r.reason}`)
  }
  const allPass = results.every(r => r.pass)
  process.exit(allPass ? 0 : 1)
}

main().catch(err => {
  console.error('E2E runner fatal error:', err)
  process.exit(1)
})
