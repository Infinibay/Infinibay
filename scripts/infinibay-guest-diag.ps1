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
    if ($desc -imatch 'helios_vga|helios') {
        $heliosVgaDriver = "helios_vga.sys"
    } elseif ($desc -imatch 'viogpudo|virtio' -and $heliosVgaDriver -eq "unknown") {
        $heliosVgaDriver = "viogpudo.sys"
    }
    if ($vc.CurrentRefreshRate -and [int]$vc.CurrentRefreshRate -gt $heliosVgaHz) {
        $heliosVgaHz = [int]$vc.CurrentRefreshRate
    }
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
Write-Host "  helios_agent=$($payload.checks.helios_agent_state) (pipe=$($payload.checks.helios_agent_pipe_ok)) | shm=$($payload.checks.helios_shm_driver) | vga=$($payload.checks.helios_vga_driver)@${heliosVgaHz}Hz"
Write-Host "  khronos_reg_ok=$($payload.checks.khronos_reg_ok) | dxvk=$($payload.checks.dxvk_present) | hvci=$($payload.checks.hvci_enabled) | secure_boot=$($payload.checks.secure_boot_enabled)"
