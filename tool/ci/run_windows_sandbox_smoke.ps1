# Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
# Licensed under the PolyForm Noncommercial License 1.0.0.
# Commercial use is prohibited without separate written authorization.
# See LICENSE and COMMERCIAL.md in the repository root.

<#
.SYNOPSIS
  Runs PeriodIQ's zero-leakage Windows dual-layer verification sandbox:
    - Layer A: Pure C++ CTest unit suite (windows/tests) inside %TEMP%\piq_win_ut_<uuid>
    - Layer B: Debug-only PERIODIQ_TEST_ISOLATION smoke binary inside %TEMP%\piq_win_test_<uuid>
  NEVER launches Release periodiq.exe and NEVER touches %LOCALAPPDATA%\PeriodIQ-v4.
#>
[CmdletBinding()]
param(
  [switch]$SkipLayerB
)

$ErrorActionPreference = 'Stop'

function Resolve-ToolPath {
  param(
    [Parameter(Mandatory = $true)][string]$ExeName,
    [string]$VsRelativePath = ''
  )
  $cmd = Get-Command $ExeName -ErrorAction SilentlyContinue
  if ($cmd) {
    return $cmd.Source
  }
  $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
  if ((Test-Path $vswhere) -and $VsRelativePath) {
    $vsRoot = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if ($LASTEXITCODE -eq 0 -and $vsRoot) {
      $candidate = Join-Path $vsRoot $VsRelativePath
      if (Test-Path $candidate) {
        return $candidate
      }
    }
  }
  throw "Required tool not found: $ExeName"
}

function Remove-DirVerified {
  param([string]$Path)
  if (-not $Path -or -not (Test-Path $Path)) {
    return
  }
  for ($attempt = 0; $attempt -lt 6; $attempt++) {
    try {
      Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
    } catch {
      Start-Sleep -Milliseconds 300
    }
    if (-not (Test-Path $Path)) {
      return
    }
  }
  if (Test-Path $Path) {
    throw "Temp directory cleanup leaked: $Path"
  }
}

$codingRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$windowsSrc = Join-Path $codingRoot 'windows'
$testsSrc = Join-Path $windowsSrc 'tests'
$tempBase = [System.IO.Path]::GetTempPath().TrimEnd('\')

$cmakeExe = Resolve-ToolPath -ExeName 'cmake.exe' -VsRelativePath 'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe'
$ctestExe = Resolve-ToolPath -ExeName 'ctest.exe' -VsRelativePath 'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\ctest.exe'

$runUuid = [guid]::NewGuid().ToString('D')
$utBuildDir = Join-Path $tempBase ("piq_win_ut_" + $runUuid)
$sandboxDir = Join-Path $tempBase ("piq_win_test_" + $runUuid)
$isoBuildDir = Join-Path $tempBase ("piq_win_iso_build_" + $runUuid)
$isoBundleDir = Join-Path $tempBase ("piq_win_iso_bundle_" + $runUuid)

$prevSandbox = $env:PIQ_TEST_SANDBOX_ROOT
$prevSimFail = $env:PIQ_TEST_SIMULATE_WV2_FAIL
$activeProcs = New-Object System.Collections.Generic.List[System.Diagnostics.Process]

function Invoke-IsolatedExe {
  param(
    [Parameter(Mandatory = $true)][string]$ExePath,
    [string[]]$Arguments = @(),
    [string]$SandboxRoot = '',
    [string]$SimulateFail = '',
    [int]$TimeoutSeconds = 45
  )
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $ExePath
  $psi.WorkingDirectory = Split-Path -Parent $ExePath
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardError = $true
  $psi.RedirectStandardOutput = $true
  if ($Arguments.Count -gt 0) {
    $psi.Arguments = ($Arguments | ForEach-Object {
      if ($_ -match '\s') { '"' + $_ + '"' } else { $_ }
    }) -join ' '
  }
  $null = $psi.EnvironmentVariables.Remove('PIQ_TEST_SANDBOX_ROOT')
  $null = $psi.EnvironmentVariables.Remove('PIQ_TEST_SIMULATE_WV2_FAIL')
  if ($SandboxRoot) {
    $psi.EnvironmentVariables['PIQ_TEST_SANDBOX_ROOT'] = $SandboxRoot
  }
  if ($SimulateFail) {
    $psi.EnvironmentVariables['PIQ_TEST_SIMULATE_WV2_FAIL'] = $SimulateFail
  }

  $proc = [System.Diagnostics.Process]::Start($psi)
  $activeProcs.Add($proc)
  $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
  $stderrTask = $proc.StandardError.ReadToEndAsync()
  $finished = $proc.WaitForExit($TimeoutSeconds * 1000)
  if (-not $finished) {
    try { $proc.Kill() } catch {}
    $proc.WaitForExit(5000) | Out-Null
    throw "Isolated smoke process timed out after ${TimeoutSeconds}s: $ExePath"
  }
  $null = $stdoutTask.GetAwaiter().GetResult()
  $null = $stderrTask.GetAwaiter().GetResult()
  return $proc.ExitCode
}

try {
  Write-Host '=== Layer A: Pure C++ CTest Unit Suite ==='
  & $cmakeExe -S $testsSrc -B $utBuildDir -A x64 | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "Layer-A CMake configure failed ($LASTEXITCODE)." }

  & $cmakeExe --build $utBuildDir --config Debug | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "Layer-A CMake build failed ($LASTEXITCODE)." }

  & $ctestExe --test-dir $utBuildDir -C Debug --output-on-failure | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "Layer-A CTest failed ($LASTEXITCODE)." }

  Write-Host 'Layer A CTest: PASS'

  if (-not $SkipLayerB) {
    Write-Host '=== Layer B: Debug-Only PERIODIQ_TEST_ISOLATION Sandbox Smoke ==='
    $fvmExe = Resolve-ToolPath -ExeName 'fvm.exe'

    # Generate Flutter Windows ephemeral headers & assets in Debug mode without launching.
    Push-Location $codingRoot
    try {
      & $fvmExe flutter build windows --debug --config-only | Out-Host
      if ($LASTEXITCODE -ne 0) {
        throw "fvm flutter build windows --debug --config-only failed ($LASTEXITCODE)."
      }
    } finally {
      Pop-Location
    }

    New-Item -ItemType Directory -Path $sandboxDir -Force | Out-Null
    New-Item -ItemType Directory -Path $isoBuildDir -Force | Out-Null
    New-Item -ItemType Directory -Path $isoBundleDir -Force | Out-Null

    & $cmakeExe -S $windowsSrc -B $isoBuildDir -A x64 `
      -DPIQ_ENABLE_TEST_ISOLATION=ON `
      "-DCMAKE_INSTALL_PREFIX=$isoBundleDir" | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Layer-B CMake configure failed ($LASTEXITCODE)." }

    & $cmakeExe --build $isoBuildDir --config Debug --target INSTALL | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Layer-B CMake build/install failed ($LASTEXITCODE)." }

    $isoExe = Join-Path $isoBundleDir 'periodiq.exe'
    if (-not (Test-Path $isoExe)) {
      throw "Missing isolated Debug executable: $isoExe"
    }

    # Test B1: Missing PIQ_TEST_SANDBOX_ROOT MUST fail closed with exit code 2.
    $rcMissing = Invoke-IsolatedExe -ExePath $isoExe -TimeoutSeconds 15
    if ($rcMissing -ne 2) {
      throw "Expected exit code 2 when PIQ_TEST_SANDBOX_ROOT is missing, got $rcMissing."
    }
    Write-Host "Layer B1 (missing sandbox env rejected): exit=$rcMissing PASS"

    # Test B2: Outside-%TEMP% PIQ_TEST_SANDBOX_ROOT MUST fail closed with exit code 2.
    $outsideRoot = [System.IO.Path]::GetPathRoot($tempBase)
    $rcOutside = Invoke-IsolatedExe -ExePath $isoExe -SandboxRoot $outsideRoot -TimeoutSeconds 15
    if ($rcOutside -ne 2) {
      throw "Expected exit code 2 when PIQ_TEST_SANDBOX_ROOT is outside TEMP, got $rcOutside."
    }
    Write-Host "Layer B2 (outside-TEMP sandbox env rejected): exit=$rcOutside PASS"

    # Test B3: Simulated WebView2 failure exits non-zero cleanly (WIN-003).
    $failReport = Join-Path $sandboxDir 'wv2_fail.json'
    $rcFail = Invoke-IsolatedExe -ExePath $isoExe `
      -SandboxRoot $sandboxDir `
      -SimulateFail '1' `
      -Arguments @("--piq-smoke-report=$failReport") `
      -TimeoutSeconds 30
    if ($rcFail -eq 0) {
      throw 'Expected non-zero exit code under simulated WebView2 failure.'
    }
    Write-Host "Layer B3 (simulated WV2 failure exit non-zero): exit=$rcFail PASS"

    # Test B4: Live isolated %TEMP% WebView2 InPrivate + Headless FlutterEngine smoke.
    $smokeReport = Join-Path $sandboxDir 'smoke.json'
    $rcOk = Invoke-IsolatedExe -ExePath $isoExe `
      -SandboxRoot $sandboxDir `
      -Arguments @("--piq-smoke-report=$smokeReport") `
      -TimeoutSeconds 45
    if ($rcOk -ne 0) {
      throw "Expected exit code 0 in valid isolated smoke run, got $rcOk."
    }
    if (-not (Test-Path $smokeReport)) {
      throw "Smoke report missing: $smokeReport"
    }
    $report = Get-Content -LiteralPath $smokeReport -Raw | ConvertFrom-Json
    Write-Host ("Layer B4 report: " + ($report | ConvertTo-Json -Compress))
    if (-not $report.ok -or -not $report.inPrivate -or -not $report.settingsLocked -or
        -not $report.cspHeaderEmitted -or -not $report.bridgeReady -or
        ($null -eq $report.blockedExternalCount) -or ($report.blockedExternalCount -ne 0) -or
        -not $report.dom.tokenUndefined -or -not $report.dom.hasCspMeta -or
        -not $report.dom.hasPiqCore -or
        -not $report.dom.vaultSetupOk -or -not $report.dom.vaultLockOk -or
        -not $report.dom.vaultUnlockOk -or
        $report.dom.origin -ne 'https://appassets.periodiq.local') {
      throw ("Layer-B smoke assertions failed: " + ($report | ConvertTo-Json -Compress))
    }
    $smokeDbPath = Join-Path $sandboxDir 'PeriodIQ-v4\data\periodiq_v4.db'
    $smokeMetaPath = Join-Path $sandboxDir 'PeriodIQ-v4\data\vault_meta.json'
    if (-not (Test-Path $smokeDbPath -PathType Leaf) -or -not (Test-Path $smokeMetaPath -PathType Leaf)) {
      throw "Layer-B vault files missing in sandbox (db=$smokeDbPath, meta=$smokeMetaPath)."
    }
    Write-Host 'Layer B4 (isolated WebView2 InPrivate + CSP + token deletion + vault.setup/lock/unlock SQLCipher round-trip): PASS'
  }

  Write-Host '=== Windows Sandbox Smoke: ALL PASSED ==='
} finally {
  $env:PIQ_TEST_SANDBOX_ROOT = $prevSandbox
  $env:PIQ_TEST_SIMULATE_WV2_FAIL = $prevSimFail
  foreach ($p in $activeProcs) {
    try {
      if ($p -and -not $p.HasExited) {
        $p.Kill()
        $p.WaitForExit(3000) | Out-Null
      }
    } catch {}
    try { $p.Dispose() } catch {}
  }
  Remove-DirVerified -Path $utBuildDir
  Remove-DirVerified -Path $isoBuildDir
  Remove-DirVerified -Path $isoBundleDir
  Remove-DirVerified -Path $sandboxDir
}
