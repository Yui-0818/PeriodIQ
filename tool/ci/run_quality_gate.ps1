# Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
# Licensed under the PolyForm Noncommercial License 1.0.0.
# Commercial use is prohibited without separate written authorization.
# See LICENSE and COMMERCIAL.md in the repository root.

[CmdletBinding()]
param(
    [ValidateSet('PR', 'Release')]
    [string]$Mode = 'PR',

    [ValidateSet('All', 'Static', 'Security', 'Algo')]
    [string]$Scope = 'All'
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

Push-Location $RepoRoot
try {
    if (-not (Get-Command fvm -ErrorAction SilentlyContinue)) {
        throw 'fvm is required on PATH. Bare global flutter/dart is forbidden.'
    }

    if ($Mode -eq 'Release') {
        Write-Host '[PENDING] Release gate packaging steps activate in M7/M8:' -ForegroundColor Yellow
        Write-Host '  - M7: Android bundletool AAB audit, apksigner v2+v3, zipalign -P 16, D2D XML'
        Write-Host '  - M8: Windows Layer-A CTest, Layer-B sandbox smoke, PE CFG & native_assets.json scan'
        Write-Host '  - M8: SHA256SUMS.txt generation from final release tag HEAD/tree SHA'
        exit 2
    }

    # Validate single-source policy JSON & GitHub Actions workflow YAML when python3/python is available.
    $pyCmd = Get-Command python -ErrorAction SilentlyContinue
    if ($null -eq $pyCmd) { $pyCmd = Get-Command python3 -ErrorAction SilentlyContinue }

    if ($Scope -in @('All', 'Static')) {
        if ($null -ne $pyCmd) {
            Invoke-Checked 'Validate privacy_gate_policy.json' {
                & $pyCmd.Source -c "import json; json.load(open('tool/ci/privacy_gate_policy.json', encoding='utf-8'))"
            }
            Invoke-Checked 'Validate .github/workflows/ci.yml' {
                & $pyCmd.Source -c "import yaml; yaml.safe_load(open('.github/workflows/ci.yml', encoding='utf-8'))"
            }
        }
        Invoke-Checked 'fvm flutter analyze' { fvm flutter analyze }
        Invoke-Checked 'Gate 1 — architecture, security invariants, negative self-tests, i18n' {
            fvm flutter test test/architecture/ test/i18n/
        }
    }

    if ($Scope -in @('All', 'Security')) {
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

    if ($Scope -in @('All', 'Algo')) {
        Invoke-Checked 'Gate 3 — golden vector CLI (71 v1 vectors + constants)' {
            fvm dart run test/algo/golden_vector_cli.dart
        }
        Invoke-Checked 'Gate 3B & 5A — core, algo, critical-chain integrity, stress probe, ppg, platform parity tests' {
            fvm flutter test test/core/ test/algo/ test/stress/v4_1_stress_probe_test.dart test/platform/
        }
    }

    Write-Host "PeriodIQ Quality Gate ($Mode / $Scope) PASSED." -ForegroundColor Green
} finally {
    Pop-Location
}
