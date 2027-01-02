# Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
# Licensed under the PolyForm Noncommercial License 1.0.0.
# Commercial use is prohibited without separate written authorization.
# See LICENSE and COMMERCIAL.md in the repository root.

[CmdletBinding()]
param(
    [ValidateSet('PR', 'Release')]
    [string]$Mode = 'PR',

    [ValidateSet('All', 'Static', 'Security', 'Algo')]
    [string]$Scope = 'All',

    [string]$KeystorePropsPath = '',
    [string]$BundletoolJar = '',
    [string]$SdkDir = '',
    [string]$BuildToolsVersion = '',
    [string]$OutputDir = '',
    [switch]$SkipBuild,
    [switch]$SkipAndroid,
    [switch]$SkipWindows,
    [switch]$SkipSandboxSmoke,
    [switch]$GenerateSums
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

function Invoke-Checked {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][scriptblock]$Command
    )
    Write-Host "==> $Label" -ForegroundColor Cyan
    & $Command
    if ($LASTEXITCODE -ne 0) {
        throw "Step failed ($LASTEXITCODE): $Label"
    }
}

function Invoke-PrGates {
    param(
        [Parameter(Mandatory = $true)][string]$GateScope,
        [Parameter(Mandatory = $true)][string]$GateMode
    )

    if ($GateScope -in @('All', 'Static')) {
        # CI-009: Validate single-source policy JSON natively in PowerShell (never skipped when Python is absent).
        Write-Host '==> Validate privacy_gate_policy.json (native ConvertFrom-Json)' -ForegroundColor Cyan
        $policyFile = Join-Path $RepoRoot 'tool\ci\privacy_gate_policy.json'
        if (-not (Test-Path $policyFile -PathType Leaf)) {
            throw "Missing single-source policy JSON: $policyFile"
        }
        $null = Get-Content -Path $policyFile -Raw -Encoding UTF8 | ConvertFrom-Json

        # CI-009: Validate GitHub Actions workflow YAML when PyYAML is available; fail closed in Release mode, warn loudly in PR mode.
        $pyCmd = Get-Command python -ErrorAction SilentlyContinue
        if ($null -eq $pyCmd) { $pyCmd = Get-Command python3 -ErrorAction SilentlyContinue }
        $yamlValidated = $false
        if ($null -ne $pyCmd) {
            & $pyCmd.Source -c "import yaml" 2>$null
            if ($LASTEXITCODE -eq 0) {
                Invoke-Checked 'Validate .github/workflows/ci.yml (PyYAML)' {
                    & $pyCmd.Source -c "import yaml; yaml.safe_load(open('.github/workflows/ci.yml', encoding='utf-8'))"
                }
                $yamlValidated = $true
            }
        }
        if (-not $yamlValidated) {
            if ($GateMode -eq 'Release') {
                throw 'PyYAML (python + pyyaml) is required in Release mode to validate .github/workflows/ci.yml.'
            }
            Write-Warning 'Python/PyYAML not available on PATH; skipped .github/workflows/ci.yml YAML schema validation in PR mode (required in Release mode).'
        }

        Invoke-Checked 'fvm flutter analyze' { fvm flutter analyze }
        Invoke-Checked 'Gate 1 — architecture, security invariants, negative self-tests, i18n' {
            fvm flutter test test/architecture/ test/i18n/
        }
        Invoke-Checked 'Gate 4B — Privacy Gate v3 poisoned-fixture self-test' {
            fvm dart run tool/ci/verify_release_artifacts.dart --self-test
        }
    }

    if ($GateScope -in @('All', 'Security')) {
        Invoke-Checked 'Gate 2 — data, bridge, domain, security contracts' {
            fvm flutter test test/data/ test/bridge/ test/domain/ test/security/
        }
        $webContractTest = Join-Path $RepoRoot 'test\web_runtime\critical_chain_web_contracts.test.mjs'
        if (-not (Test-Path $webContractTest)) {
            throw "Missing Gate 2C web contract suite: $webContractTest"
        }
        $webContractTests = @(Get-ChildItem -Path (Join-Path $RepoRoot 'test\web_runtime') -Filter '*.test.mjs')
        Invoke-Checked 'Gate 2C — Node web runtime contracts' {
            node --test ($webContractTests | ForEach-Object { $_.FullName })
        }
    }

    if ($GateScope -in @('All', 'Algo')) {
        Invoke-Checked 'Gate 3 — golden vector CLI (71 v1 vectors + constants)' {
            fvm dart run test/algo/golden_vector_cli.dart
        }
        Invoke-Checked 'Gate 3B & 5A — core, algo, critical-chain integrity, stress probe, ppg, platform parity tests' {
            fvm flutter test test/core/ test/algo/ test/stress/v4_1_stress_probe_test.dart test/platform/
        }
    }
}

function Get-PubspecVersionName {
    $raw = Get-Content -Path (Join-Path $RepoRoot 'pubspec.yaml') -Raw -Encoding UTF8
    $m = [regex]::Match($raw, '(?m)^version:\s*([^\s#+]+)\+\d+')
    if (-not $m.Success) { throw 'Unable to parse version from pubspec.yaml.' }
    return $m.Groups[1].Value
}

Push-Location $RepoRoot
try {
    if (-not (Get-Command fvm -ErrorAction SilentlyContinue)) {
        throw 'fvm is required on PATH. Bare global flutter/dart is forbidden.'
    }

    if ($Mode -eq 'PR') {
        Invoke-PrGates -GateScope $Scope -GateMode $Mode
        Write-Host "PeriodIQ Quality Gate ($Mode / $Scope) PASSED." -ForegroundColor Green
        return
    }

    # --- Release Mode: PR Gate + Gate 5B Sandbox + Builds + Gate 4B Privacy Gate v3 ---
    Invoke-PrGates -GateScope 'All' -GateMode $Mode

    if (-not $SkipWindows -and -not $SkipSandboxSmoke) {
        $smokeScript = Join-Path $RepoRoot 'tool\ci\run_windows_sandbox_smoke.ps1'
        if (-not (Test-Path $smokeScript -PathType Leaf)) {
            throw "Missing Gate 5B Windows sandbox smoke script: $smokeScript"
        }
        Invoke-Checked 'Gate 5B — Windows Layer-A CTest & Layer-B %TEMP% sandbox smoke' {
            powershell -NoProfile -ExecutionPolicy Bypass -File $smokeScript
        }
    }

    $prevKeystore = $env:PIQ_KEYSTORE_PROPERTIES
    $prevBundletool = $env:PIQ_BUNDLETOOL_JAR
    try {
        if (-not [string]::IsNullOrWhiteSpace($KeystorePropsPath)) {
            $env:PIQ_KEYSTORE_PROPERTIES = $KeystorePropsPath
        }
        if (-not [string]::IsNullOrWhiteSpace($BundletoolJar)) {
            $env:PIQ_BUNDLETOOL_JAR = $BundletoolJar
        }

        if (-not $SkipBuild) {
            if (-not $SkipAndroid) {
                if ([string]::IsNullOrWhiteSpace($env:PIQ_KEYSTORE_PROPERTIES) -and -not (Test-Path (Join-Path $RepoRoot 'keystore.properties'))) {
                    throw 'Release Android build requires -KeystorePropsPath, PIQ_KEYSTORE_PROPERTIES, or local keystore.properties (fail-closed).'
                }
                Invoke-Checked 'Build Android Release split-per-abi APKs' {
                    fvm flutter build apk --release --split-per-abi
                }
                Invoke-Checked 'Build Android Release AAB' {
                    fvm flutter build appbundle --release
                }
            }
            if (-not $SkipWindows) {
                Invoke-Checked 'Build Windows x64 Release' {
                    fvm flutter build windows --release
                }
            }
        }

        $versionName = Get-PubspecVersionName
        $winReleaseDir = Join-Path $RepoRoot 'build\windows\x64\runner\Release'
        $winZipPath = ''
        $stagedArtifacts = New-Object System.Collections.Generic.List[string]
        $verifyArgs = New-Object System.Collections.Generic.List[string]
        $verifyArgs.Add('tool/ci/verify_release_artifacts.dart')
        $verifyArgs.Add('--repo-root')
        $verifyArgs.Add($RepoRoot)

        if (-not $SkipWindows) {
            if (-not (Test-Path $winReleaseDir -PathType Container)) {
                throw "Windows Release directory missing: $winReleaseDir"
            }
            if (-not [string]::IsNullOrWhiteSpace($OutputDir)) {
                New-Item -Path $OutputDir -ItemType Directory -Force | Out-Null
                $winZipPath = Join-Path $OutputDir "PeriodIQ-v${versionName}-windows-x64.zip"
                if (Test-Path $winZipPath) { Remove-Item -Path $winZipPath -Force }
                Add-Type -AssemblyName System.IO.Compression.FileSystem
                [System.IO.Compression.ZipFile]::CreateFromDirectory($winReleaseDir, $winZipPath, [System.IO.Compression.CompressionLevel]::Optimal, $false)
                $stagedArtifacts.Add($winZipPath)
            }
            $winVerifyScript = Join-Path $RepoRoot 'tool\ci\verify_windows_release.ps1'
            Invoke-Checked 'Gate 4B — verify_windows_release.ps1 (native_assets, PE CFG, forbidden strings, notices)' {
                if (-not [string]::IsNullOrWhiteSpace($winZipPath)) {
                    powershell -NoProfile -ExecutionPolicy Bypass -File $winVerifyScript -WindowsDir $winReleaseDir -WindowsZip $winZipPath
                } else {
                    powershell -NoProfile -ExecutionPolicy Bypass -File $winVerifyScript -WindowsDir $winReleaseDir
                }
            }
            $verifyArgs.Add('--windows-dir')
            $verifyArgs.Add($winReleaseDir)
            if (-not [string]::IsNullOrWhiteSpace($winZipPath)) {
                $verifyArgs.Add('--windows-zip')
                $verifyArgs.Add($winZipPath)
            }
        }

        if (-not $SkipAndroid) {
            $apkDir = Join-Path $RepoRoot 'build\app\outputs\flutter-apk'
            $apks = @(Get-ChildItem -Path $apkDir -Filter '*release*.apk' -File -ErrorAction SilentlyContinue | Sort-Object Name)
            if ($apks.Count -eq 0) {
                throw "No Android release APKs found in $apkDir"
            }
            foreach ($apk in $apks) {
                $dest = $apk.FullName
                if (-not [string]::IsNullOrWhiteSpace($OutputDir)) {
                    New-Item -Path $OutputDir -ItemType Directory -Force | Out-Null
                    $dest = Join-Path $OutputDir $apk.Name
                    Copy-Item -Path $apk.FullName -Destination $dest -Force
                }
                $stagedArtifacts.Add($dest)
                $verifyArgs.Add('--apk')
                $verifyArgs.Add($dest)
            }
            $aabPath = Join-Path $RepoRoot 'build\app\outputs\bundle\release\app-release.aab'
            if (Test-Path $aabPath -PathType Leaf) {
                $verifyArgs.Add('--aab')
                $verifyArgs.Add($aabPath)
            }
            if (-not [string]::IsNullOrWhiteSpace($SdkDir)) {
                $verifyArgs.Add('--sdk-dir')
                $verifyArgs.Add($SdkDir)
            }
            if (-not [string]::IsNullOrWhiteSpace($BuildToolsVersion)) {
                $verifyArgs.Add('--build-tools-version')
                $verifyArgs.Add($BuildToolsVersion)
            }
            if (-not [string]::IsNullOrWhiteSpace($env:PIQ_BUNDLETOOL_JAR)) {
                $verifyArgs.Add('--bundletool-jar')
                $verifyArgs.Add($env:PIQ_BUNDLETOOL_JAR)
            }
        }

        if (($GenerateSums -or -not [string]::IsNullOrWhiteSpace($OutputDir)) -and $stagedArtifacts.Count -gt 0) {
            $sumsTarget = if (-not [string]::IsNullOrWhiteSpace($OutputDir)) {
                Join-Path $OutputDir 'SHA256SUMS.txt'
            } else {
                Join-Path $RepoRoot 'build\SHA256SUMS.txt'
            }
            $verifyArgs.Add('--generate-sums')
            $verifyArgs.Add($sumsTarget)
        }

        Invoke-Checked 'Gate 4B — Dual-Platform Privacy Gate v3 (R1-R12)' {
            & fvm dart run @verifyArgs
        }
    } finally {
        $env:PIQ_KEYSTORE_PROPERTIES = $prevKeystore
        $env:PIQ_BUNDLETOOL_JAR = $prevBundletool
    }

    Write-Host "PeriodIQ Quality Gate (Release) PASSED." -ForegroundColor Green
} finally {
    Pop-Location
}
