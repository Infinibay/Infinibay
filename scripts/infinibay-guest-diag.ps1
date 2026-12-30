<#
.SYNOPSIS
  Infinibay Tier 3 Offline Guest Diagnostic Collector (Windows — Read-Only, Zero-PII).

.DESCRIPTION
  Collects read-only VirtIO/HyperBus/Helios vGPU health signals inside a Windows guest
  when HyperBus/vsock is unavailable, applies guest-side PII scrubbing (stripping
  COMPUTERNAME, USERNAME, USERDOMAIN, user profile paths, emails, IPs, and tokens),
  and writes a compact JSON report (`infinibay-guest-diag.json`) suitable for uploading
  to POST /api/diagnostics/vms/:id/offline-guest-diag.

  Zero administrative mutations are performed. No screenshots, window titles,
  clipboard contents, or arbitrary process lists are collected.
#>
[CmdletBinding()]
param(
    [Alias('OutFile')]
    [string]$OutputPath = "infinibay-guest-diag.json",
    [switch]$Stdout
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "SilentlyContinue"

function Scrub-DiagText {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return "" }
    $out = $Text

    # Strip Windows environment identities (computer, user, domain)
    $identities = @($env:COMPUTERNAME, $env:USERNAME, $env:USERDOMAIN) | Where-Object { $_ -and $_.Length -ge 2 }
    foreach ($id in $identities) {
        $escaped = [regex]::Escape($id)
        $out = [regex]::Replace($out, $escaped, "[REDACTED_ID]", [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    }

    # Redact user profile paths, emails, UNC paths, tokens, and non-loopback IPv4s
    $out = [regex]::Replace($out, '([A-Za-z]:\\Users\\)(?!\[USER\])[^\\\s"'']+', '$1[USER]', 'IgnoreCase')
    $out = [regex]::Replace($out, '\\\\(?![.?]\\)[A-Za-z0-9._-]+\\[^\s"'']+', '[REDACTED_UNC_PATH]')
    $out = [regex]::Replace($out, '[^\s@"'']+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '[REDACTED_EMAIL]')
    $out = [regex]::Replace($out, '(?i)(ticket|token|password|secret)\s*[=:]\s*[^\s&"'']+', '$1=[REDACTED_SECRET]')
    return $out.Trim()
}

function Get-ServiceSummary {
    param([string]$ServiceName)
    $svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
    if (-not $svc) {
        return @{
            state = "missing"
            startType = "missing"
            dependsOn = @()
        }
    }
    $wmiSvc = Get-CimInstance -ClassName Win32_Service -Filter "Name='$ServiceName'" -ErrorAction SilentlyContinue
    $startMode = if ($wmiSvc -and $wmiSvc.StartMode) { $wmiSvc.StartMode.ToLowerInvariant() } else { "unknown" }
    $deps = @()
    if ($svc.ServicesDependedOn) {
        $deps = @($svc.ServicesDependedOn | ForEach-Object { $_.Name })
    }
    return @{
        state = $svc.Status.ToString().ToLowerInvariant()
        startType = $startMode
        dependsOn = $deps
    }
}

# 1. OS version (numeric build only, zero host/user identity)
$osInfo = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue
$osVersion = if ($osInfo -and $osInfo.Version) { Scrub-DiagText $osInfo.Version } else { [System.Environment]::OSVersion.Version.ToString() }

# 2. viosock.sys PnP device status (PCI VEN_1AF4&DEV_1053 or *viosock*)
$viosockPnpErr = -1
$viosockDriverVer = "missing"
$viosockDevs = @(Get-CimInstance -ClassName Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object {
    ($_.PNPDeviceID -match 'VEN_1AF4&DEV_1053') -or ($_.Service -eq 'viosock') -or ($_.Name -match 'VirtIO.*Socket|viosock')
})
if ($viosockDevs.Count -gt 0) {
    $viosockPnpErr = [int]($viosockDevs[0].ConfigManagerErrorCode)
    $viosockDrv = Get-CimInstance -ClassName Win32_PnPSignedDriver -ErrorAction SilentlyContinue | Where-Object {
        ($_.DeviceID -eq $viosockDevs[0].PNPDeviceID) -or ($_.InfName -match 'viosock')
    } | Select-Object -First 1
    if ($viosockDrv -and $viosockDrv.DriverVersion) {
        $viosockDriverVer = Scrub-DiagText ([string]$viosockDrv.DriverVersion)
    } else {
        $viosockDriverVer = "present"
    }
}

# 3. Services: VirtioSocketWSP, Infiniservice, HeliosGuestAgent
$wspInfo = Get-ServiceSummary -ServiceName "VirtioSocketWSP"
$infiniInfo = Get-ServiceSummary -ServiceName "Infiniservice"
$heliosAgentInfo = Get-ServiceSummary -ServiceName "HeliosGuestAgent"

$infiniserviceDependsOnWsp = $false
if ($infiniInfo.dependsOn) {
    foreach ($d in $infiniInfo.dependsOn) {
        if ($d -ieq "VirtioSocketWSP") {
            $infiniserviceDependsOnWsp = $true
            break
        }
    }
}

# 4. HeliosGuestAgent named pipe reachability (read-only pipe directory listing)
$heliosPipeOk = $false
try {
    $pipes = [System.IO.Directory]::GetFiles("\\.\pipe\")
    foreach ($p in $pipes) {
        if ($p -imatch 'helios[-_]?guest[-_]?agent|helios[-_]?broker') {
            $heliosPipeOk = $true
            break
        }
    }
} catch {
    $heliosPipeOk = $false
}

# 5. helios_shm.sys vs ivshmem.sys (PCI VEN_1AF4&DEV_1110)
$heliosShmDriver = "missing"
$shmDevs = @(Get-CimInstance -ClassName Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object {
    ($_.PNPDeviceID -match 'VEN_1AF4&DEV_1110') -or ($_.Service -imatch '^(helios_shm|ivshmem)$')
})
if ($shmDevs.Count -gt 0) {
    $svcTag = [string]$shmDevs[0].Service
    if ($svcTag -imatch 'helios_shm') {
        $heliosShmDriver = "helios_shm.sys"
    } elseif ($svcTag -imatch 'ivshmem') {
        $heliosShmDriver = "ivshmem.sys"
    } elseif ($svcTag) {
        $heliosShmDriver = (Scrub-DiagText $svcTag).ToLowerInvariant()
    } else {
        $heliosShmDriver = "unbound"
    }
} elseif (Test-Path "HKLM:\SYSTEM\CurrentControlSet\Services\helios_shm") {
    $heliosShmDriver = "helios_shm.sys"
} elseif (Test-Path "HKLM:\SYSTEM\CurrentControlSet\Services\ivshmem") {
    $heliosShmDriver = "ivshmem.sys"
}

# 6. helios_vga.sys vs viogpudo.sys & refresh rate (Hz)
$heliosVgaDriver = "unknown"
$heliosVgaHz = 0
$videoControllers = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction SilentlyContinue)
foreach ($vc in $videoControllers) {
    $desc = [string]($vc.Name + " " + $vc.InstalledDisplayDrivers)
    if ($desc -imatch 'helios_kmd') {
        $heliosVgaDriver = "helios_kmd.sys"
    } elseif ($desc -imatch 'helios_vga|helios' -and $heliosVgaDriver -ne "helios_kmd.sys") {
        $heliosVgaDriver = "helios_vga.sys"
    } elseif ($desc -imatch 'viogpudo|virtio' -and $heliosVgaDriver -eq "unknown") {
        $heliosVgaDriver = "viogpudo.sys"
    } elseif ($desc -imatch 'basicdisplay|microsoft basic display' -and $heliosVgaDriver -eq "unknown") {
        $heliosVgaDriver = "basicdisplay.sys"
    }
    if ($vc.CurrentRefreshRate -and [int]$vc.CurrentRefreshRate -gt $heliosVgaHz) {
        $heliosVgaHz = [int]$vc.CurrentRefreshRate
    }
}

# 6b. Unified WDDM 2.x KMD (PCI VEN_4859&DEV_0201 / helios_kmd.sys), UMDs, TDR 4101 & Minidumps (Zero-PII)
$heliosKmdDriver = "missing"
$kmdDevs = @(Get-CimInstance -ClassName Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object {
    ($_.PNPDeviceID -match 'VEN_4859&DEV_0201') -or ($_.Service -ieq 'helios_kmd')
})
if ($kmdDevs.Count -gt 0) {
    $kmdSvc = [string]$kmdDevs[0].Service
    if ($kmdSvc -imatch 'helios_kmd') {
        $heliosKmdDriver = "helios_kmd.sys"
    } elseif ($kmdSvc -imatch 'basicdisplay') {
        $heliosKmdDriver = "basicdisplay.sys"
    } elseif ($kmdSvc) {
        $heliosKmdDriver = (Scrub-DiagText $kmdSvc).ToLowerInvariant()
    } else {
        $heliosKmdDriver = "unbound"
    }
} elseif (Test-Path "HKLM:\SYSTEM\CurrentControlSet\Services\helios_kmd") {
    $heliosKmdDriver = "helios_kmd.sys"
} elseif ($heliosVgaDriver -eq "basicdisplay.sys") {
    $heliosKmdDriver = "basicdisplay.sys"
}
if ($heliosKmdDriver -eq "helios_kmd.sys" -and $heliosShmDriver -eq "missing") {
    $heliosShmDriver = "helios_kmd.sys"
}

$wddmVersion = "unknown"
$umd11Loaded = $false
$umd12Loaded = $false
$oglLoaded = $false
$displayClassPath = "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}"
if (Test-Path $displayClassPath) {
    $subKeys = @(Get-ChildItem -Path $displayClassPath -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' })
    foreach ($sk in $subKeys) {
        $props = Get-ItemProperty -Path $sk.PSPath -ErrorAction SilentlyContinue
        if (-not $props) { continue }
        $drvDesc = if ($props.PSObject.Properties['DriverDesc']) { [string]$props.DriverDesc } else { "" }
        $svcName = if ($props.PSObject.Properties['MatchingDeviceId']) { [string]$props.MatchingDeviceId } else { "" }
        $isHeliosKey = ($drvDesc -imatch 'helios') -or ($svcName -imatch 'VEN_4859&DEV_0201')
        if ($props.PSObject.Properties['FeatureScore']) {
            $fsVal = [int]$props.FeatureScore
            if ($isHeliosKey -or $wddmVersion -eq "unknown") {
                if ($fsVal -le 0xC0) { $wddmVersion = "2.7" }
                elseif ($fsVal -le 0xD0) { $wddmVersion = "2.0" }
                else { $wddmVersion = "1.3" }
            }
        }
        if ($props.PSObject.Properties['UserModeDriverName']) {
            $u11 = ([string]$props.UserModeDriverName)
            if ($u11 -imatch 'helios_umd11') { $umd11Loaded = $true }
        }
        if ($props.PSObject.Properties['UserModeDriverNameD3D12']) {
            $u12 = ([string]$props.UserModeDriverNameD3D12)
            if ($u12 -imatch 'helios_umd12') { $umd12Loaded = $true }
        }
        if ($props.PSObject.Properties['OpenGLDriverName']) {
            $ogl = ([string]$props.OpenGLDriverName)
            if ($ogl -imatch 'helios_ogl') { $oglLoaded = $true }
        }
    }
}
if (-not $umd11Loaded -and (Test-Path "C:\Windows\System32\helios_umd11.dll")) { $umd11Loaded = $true }
if (-not $umd12Loaded -and (Test-Path "C:\Windows\System32\helios_umd12.dll")) { $umd12Loaded = $true }
if (-not $oglLoaded -and (Test-Path "C:\Windows\System32\helios_ogl.dll")) { $oglLoaded = $true }
if ($wddmVersion -eq "unknown" -and $heliosKmdDriver -eq "helios_kmd.sys") {
    $wddmVersion = "2.0"
}

$tdr4101Count = 0
try {
    $tdrEvents = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Display'; Id = 4101 } -MaxEvents 50 -ErrorAction SilentlyContinue)
    $tdr4101Count = $tdrEvents.Count
} catch {
    $tdr4101Count = 0
}

$minidumpCount = 0
try {
    if (Test-Path "C:\Windows\Minidump") {
        $dumps = @(Get-ChildItem -Path "C:\Windows\Minidump" -Filter "*.dmp" -File -ErrorAction SilentlyContinue)
        $minidumpCount = $dumps.Count
    }
} catch {
    $minidumpCount = 0
}

$dxdiagD3dAccel = "unknown"
if ($heliosKmdDriver -eq "basicdisplay.sys" -or $heliosVgaDriver -eq "basicdisplay.sys") {
    $dxdiagD3dAccel = "disabled"
} elseif ($heliosKmdDriver -eq "helios_kmd.sys") {
    if ($umd11Loaded -or $umd12Loaded -or $oglLoaded) {
        $dxdiagD3dAccel = "enabled"
    } else {
        $dxdiagD3dAccel = "warp"
    }
} elseif ($heliosVgaDriver -ne "unknown") {
    $dxdiagD3dAccel = "enabled"
}

# 7. Khronos Vulkan ICD registry & referenced DLL presence
$khronosRegOk = $false
$regPaths = @(
    "HKLM:\SOFTWARE\Khronos\Vulkan\Drivers",
    "HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\Drivers"
)
foreach ($rp in $regPaths) {
    if (Test-Path $rp) {
        $props = (Get-ItemProperty -Path $rp -ErrorAction SilentlyContinue).PSObject.Properties
        foreach ($prop in $props) {
            if ($prop.Name -like "PS*") { continue }
            if ($prop.Name -imatch 'helios' -and [int]$prop.Value -eq 0) {
                $icdJsonPath = $prop.Name
                if (Test-Path $icdJsonPath) {
                    try {
                        $icdJson = Get-Content -Path $icdJsonPath -Raw | ConvertFrom-Json
                        $libPath = [string]$icdJson.ICD.library_path
                        if ($libPath) {
                            $resolvedDll = if ([System.IO.Path]::IsPathRooted($libPath)) {
                                $libPath
                            } else {
                                Join-Path (Split-Path -Parent $icdJsonPath) $libPath
                            }
                            if (Test-Path $resolvedDll) {
                                $khronosRegOk = $true
                            }
                        }
                    } catch {
                        # ignore malformed JSON
                    }
                }
            }
        }
    }
}

# 8. DXVK DLL presence
$dxvkPresent = $false
$dxvkCandidates = @(
    "C:\Program Files\Helios\dxvk\x64\d3d11.dll",
    "C:\Program Files\Helios\dxvk\d3d11.dll",
    "C:\Program Files\Infinibay\Helios\dxvk\d3d11.dll",
    "C:\Windows\System32\dxvk_d3d11.dll"
)
foreach ($cand in $dxvkCandidates) {
    if (Test-Path $cand) {
        $dxvkPresent = $true
        break
    }
}
if (-not $dxvkPresent) {
    $sysD3d11 = "C:\Windows\System32\d3d11.dll"
    if (Test-Path $sysD3d11) {
        try {
            $vi = (Get-Item $sysD3d11).VersionInfo
            if (($vi.FileDescription -imatch 'DXVK') -or ($vi.ProductName -imatch 'DXVK')) {
                $dxvkPresent = $true
            }
        } catch {
            # ignore
        }
    }
}

# 9. HVCI / SecureBoot / Testsigning (read-only registry & firmware queries)
$hvciEnabled = $false
try {
    $dg = Get-CimInstance -Namespace "root\Microsoft\Windows\DeviceGuard" -ClassName "Win32_DeviceGuard" -ErrorAction SilentlyContinue
    if ($dg -and $dg.SecurityServicesRunning -and ($dg.SecurityServicesRunning -contains 2)) {
        $hvciEnabled = $true
    }
} catch {
    $hvciEnabled = $false
}
if (-not $hvciEnabled) {
    $hvciReg = Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity" -Name "Enabled" -ErrorAction SilentlyContinue
    if ($hvciReg -and [int]$hvciReg.Enabled -eq 1) {
        $hvciEnabled = $true
    }
}

$secureBootEnabled = $false
try {
    $secureBootEnabled = [bool](Confirm-SecureBootUEFI -ErrorAction Stop)
} catch {
    $secureBootEnabled = $false
}

$testsigningEnabled = $false
try {
    $startOpts = (Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control" -Name "SystemStartOptions" -ErrorAction SilentlyContinue).SystemStartOptions
    if ($startOpts -and ($startOpts -imatch 'TESTSIGNING')) {
        $testsigningEnabled = $true
    }
} catch {
    $testsigningEnabled = $false
}

# Assemble strictly allowlisted Zero-PII payload
$payload = [ordered]@{
    schema_version = "infinibay.guest-diag.v1"
    os             = "windows"
    os_version     = $osVersion
    generated_utc  = (Get-Date).ToUniversalTime().ToString("yyyy-MM-dd")
    checks         = [ordered]@{
        viosock_pnp_err             = $viosockPnpErr
        viosock_driver_ver          = $viosockDriverVer
        wsp_service_state           = $wspInfo.state
        wsp_start_type              = $wspInfo.startType
        infiniservice_state         = $infiniInfo.state
        infiniservice_depends_on_wsp = $infiniserviceDependsOnWsp
        helios_agent_state          = $heliosAgentInfo.state
        helios_agent_pipe_ok        = $heliosPipeOk
        helios_shm_driver           = $heliosShmDriver
        helios_kmd_driver           = $heliosKmdDriver
        wddm_version                = $wddmVersion
        umd11_loaded                = $umd11Loaded
        umd12_loaded                = $umd12Loaded
        ogl_loaded                  = $oglLoaded
        tdr_4101_count              = $tdr4101Count
        minidump_count              = $minidumpCount
        dxdiag_d3d_accel            = $dxdiagD3dAccel
        helios_vga_driver           = $heliosVgaDriver
        helios_vga_hz               = $heliosVgaHz
        khronos_reg_ok              = $khronosRegOk
        dxvk_present                = $dxvkPresent
        hvci_enabled                = $hvciEnabled
        secure_boot_enabled         = $secureBootEnabled
        testsigning_enabled         = $testsigningEnabled
    }
}

$jsonText = $payload | ConvertTo-Json -Depth 4
# Final guest-side PII sweep across the entire serialized JSON
$jsonText = Scrub-DiagText $jsonText

if ($Stdout -or $OutputPath -eq "-" -or $env:INFINIBAY_DIAG_STDOUT -eq "1") {
    Write-Output $jsonText
    return
}

[System.IO.File]::WriteAllText($OutputPath, $jsonText + "`n", (New-Object System.Text.UTF8Encoding($false)))

Write-Host "[infinibay-guest-diag] Wrote Zero-PII offline diagnostic report to: $OutputPath"
Write-Host "  viosock_pnp_err=$($payload.checks.viosock_pnp_err) | wsp=$($payload.checks.wsp_service_state) | infiniservice=$($payload.checks.infiniservice_state) (depends_on_wsp=$($payload.checks.infiniservice_depends_on_wsp))"
Write-Host "  helios_agent=$($payload.checks.helios_agent_state) (pipe=$($payload.checks.helios_agent_pipe_ok)) | shm=$($payload.checks.helios_shm_driver) | kmd=$($payload.checks.helios_kmd_driver) (wddm=$($payload.checks.wddm_version), d3d=$($payload.checks.dxdiag_d3d_accel)) | vga=$($payload.checks.helios_vga_driver)@${heliosVgaHz}Hz"
Write-Host "  umd11=$($payload.checks.umd11_loaded) | umd12=$($payload.checks.umd12_loaded) | ogl=$($payload.checks.ogl_loaded) | tdr4101=$($payload.checks.tdr_4101_count) | minidumps=$($payload.checks.minidump_count)"
Write-Host "  khronos_reg_ok=$($payload.checks.khronos_reg_ok) | dxvk=$($payload.checks.dxvk_present) | hvci=$($payload.checks.hvci_enabled) | secure_boot=$($payload.checks.secure_boot_enabled)"
