# Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
# Licensed under the PolyForm Noncommercial License 1.0.0.
# Commercial use is prohibited without separate written authorization.
# See LICENSE and COMMERCIAL.md in the repository root.

[CmdletBinding()]
param(
    [string]$WindowsZip = '',
    [string]$WindowsDir = '',
    [string]$PolicyPath = ''
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if ([string]::IsNullOrWhiteSpace($WindowsZip) -and [string]::IsNullOrWhiteSpace($WindowsDir)) {
    throw 'Specify -WindowsZip and/or -WindowsDir.'
}

if ([string]::IsNullOrWhiteSpace($PolicyPath)) {
    $PolicyPath = Join-Path $PSScriptRoot 'privacy_gate_policy.json'
}
if (-not (Test-Path $PolicyPath -PathType Leaf)) {
    throw "Policy manifest not found: $PolicyPath"
}

$policy = Get-Content -Path $PolicyPath -Raw -Encoding UTF8 | ConvertFrom-Json
$forbiddenExact = @($policy.forbiddenFiles.exactNamesLowercase | ForEach-Object { $_.ToLowerInvariant() })
$forbiddenExt = @($policy.forbiddenFiles.extensionsLowercase | ForEach-Object { $_.ToLowerInvariant() })
$maxUncompressed = [int64]$policy.forbiddenFiles.archiveMaxUncompressedBytes
$mandatoryTokens = @($policy.notices.mandatoryTokens)
$noticeRootName = [string]$policy.notices.rootFile
$bundledNoticeRel = ([string]$policy.notices.bundledAssetPath).Replace('/', '\').ToLowerInvariant()
$forbiddenBinStrings = @($policy.windows.forbiddenBinaryStrings)
$forbiddenPathRegexes = @($policy.windows.forbiddenPathPatterns | ForEach-Object { [regex]::new($_, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) })
$dataSuffixRegex = [regex]::new('\.(db|db-wal|db-shm|db-journal|sqlite|sqlite3|bak)$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)

function Find-BytePattern {
    param(
        [Parameter(Mandatory = $true)][byte[]]$Haystack,
        [Parameter(Mandatory = $true)][byte[]]$Needle,
        [switch]$CaseInsensitiveAscii,
        [switch]$CaseInsensitiveUtf16Le
    )
    if ($Needle.Length -eq 0 -or $Haystack.Length -lt $Needle.Length) { return -1 }
    $limit = $Haystack.Length - $Needle.Length
    for ($i = 0; $i -le $limit; $i++) {
        $match = $true
        for ($j = 0; $j -lt $Needle.Length; $j++) {
            $hb = $Haystack[$i + $j]
            $nb = $Needle[$j]
            if ($CaseInsensitiveAscii) {
                if ($hb -ge 65 -and $hb -le 90) { $hb = $hb + 32 }
                if ($nb -ge 65 -and $nb -le 90) { $nb = $nb + 32 }
            } elseif ($CaseInsensitiveUtf16Le -and (($j % 2) -eq 0)) {
                $hHi = $Haystack[$i + $j + 1]
                $nHi = $Needle[$j + 1]
                if ($hHi -eq 0 -and $hb -ge 65 -and $hb -le 90) { $hb = $hb + 32 }
                if ($nHi -eq 0 -and $nb -ge 65 -and $nb -le 90) { $nb = $nb + 32 }
            }
            if ($hb -ne $nb) {
                $match = $false
                break
            }
        }
        if ($match) { return $i }
    }
    return -1
}

function Test-NativeAssetsJson {
    param([Parameter(Mandatory = $true)][string]$FilePath, [Parameter(Mandatory = $true)][string]$Label)
    $errs = New-Object System.Collections.Generic.List[string]
    $raw = Get-Content -Path $FilePath -Raw -Encoding UTF8
    foreach ($rx in $forbiddenPathRegexes) {
        if ($rx.IsMatch($raw)) {
            $errs.Add("${Label}: native_assets.json raw content matches forbidden path pattern /$($rx.ToString())/.")
        }
    }
    try {
        $obj = $raw | ConvertFrom-Json
        $winProp = $obj.'native-assets'.PSObject.Properties['windows_x64']
        if ($null -ne $winProp) {
            $sqProp = $winProp.Value.PSObject.Properties['package:sqlite3/src/ffi/libsqlite3.g.dart']
            if ($null -ne $sqProp -and $sqProp.Value.Count -ge 2) {
                $target = [string]$sqProp.Value[1]
                if ($target -ne 'sqlite3mc.dll') {
                    $errs.Add("${Label}: native_assets.json sqlite3 target must be relative 'sqlite3mc.dll' (got '$target').")
                }
            }
        }
    } catch {
        $errs.Add("${Label}: native_assets.json invalid JSON ($($_.Exception.Message)).")
    }
    return $errs
}

function Test-WindowsPeBinary {
    param([Parameter(Mandatory = $true)][string]$ExePath, [Parameter(Mandatory = $true)][string]$Label)
    $errs = New-Object System.Collections.Generic.List[string]
    $bytes = [System.IO.File]::ReadAllBytes($ExePath)
    if ($bytes.Length -lt 64 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) {
        $errs.Add("${Label}: invalid MZ header.")
        return $errs
    }
    $peOffset = [BitConverter]::ToUInt32($bytes, 0x3C)
    if ($peOffset + 24 + 72 -gt $bytes.Length) {
        $errs.Add("${Label}: PE header out of bounds.")
        return $errs
    }
    if ($bytes[$peOffset] -ne 0x50 -or $bytes[$peOffset + 1] -ne 0x45 -or $bytes[$peOffset + 2] -ne 0 -or $bytes[$peOffset + 3] -ne 0) {
        $errs.Add("${Label}: missing PE signature.")
        return $errs
    }
    $optOffset = [int]$peOffset + 24
    $magic = [BitConverter]::ToUInt16($bytes, $optOffset)
    if ($magic -ne 0x010B -and $magic -ne 0x020B) {
        $errs.Add("${Label}: unsupported PE Optional Header magic 0x$($magic.ToString('X4')).")
        return $errs
    }
    $dllChar = [BitConverter]::ToUInt16($bytes, $optOffset + 70)
    $flagChecks = @(
        @{ Name = 'HEVA'; Mask = 0x0020 },
        @{ Name = 'ASLR/DYNAMICBASE'; Mask = 0x0040 },
        @{ Name = 'NX/DEP'; Mask = 0x0100 },
        @{ Name = 'CFG/GUARD_CF'; Mask = 0x4000 }
    )
    foreach ($fc in $flagChecks) {
        $isSet = (($dllChar -band $fc.Mask) -ne 0)
        Write-Host "  PE $($fc.Name): $isSet (0x$($fc.Mask.ToString('X4')))"
        if (-not $isSet) {
            $errs.Add("${Label}: PE DllCharacteristics (0x$($dllChar.ToString('X4'))) missing $($fc.Name) (0x$($fc.Mask.ToString('X4'))).")
        }
    }

    # Scan binary for test-isolation macros, keystore refs, and build-machine path leaks (ASCII + UTF-16LE).
    $needles = New-Object System.Collections.Generic.List[string]
    foreach ($s in $forbiddenBinStrings) { $needles.Add([string]$s) }
    $needles.Add('my_project')
    foreach ($n in $needles) {
        $asciiBytes = [System.Text.Encoding]::ASCII.GetBytes($n)
        $utf16Bytes = [System.Text.Encoding]::Unicode.GetBytes($n)
        if ((Find-BytePattern -Haystack $bytes -Needle $asciiBytes -CaseInsensitiveAscii) -ne -1) {
            $errs.Add("${Label}: PE contains forbidden ASCII string '$n'.")
        }
        if ((Find-BytePattern -Haystack $bytes -Needle $utf16Bytes -CaseInsensitiveUtf16Le) -ne -1) {
            $errs.Add("${Label}: PE contains forbidden UTF-16LE string '$n'.")
        }
    }

    $vi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($ExePath)
    if ($vi.ProductName -ne 'PeriodIQ') {
        $errs.Add("${Label}: PE ProductName must be 'PeriodIQ' (got '$($vi.ProductName)').")
    }
    if (-not ($vi.LegalCopyright -match 'PolyForm Noncommercial')) {
        $errs.Add("${Label}: PE LegalCopyright must reference PolyForm Noncommercial (got '$($vi.LegalCopyright)').")
    }
    return $errs
}

function Test-WindowsReleaseFolder {
    param([Parameter(Mandatory = $true)][string]$RootDir, [Parameter(Mandatory = $true)][string]$Label)
    $errs = New-Object System.Collections.Generic.List[string]
    $resolvedRoot = (Resolve-Path $RootDir).Path.TrimEnd('\', '/')
    $items = @(Get-ChildItem -Path $resolvedRoot -Recurse -Force)
    $scanned = 0
    $hasExe = $false
    $hasSqlite = $false
    $hasBundledNotice = $false
    $hasNoticesZ = $false

    foreach ($item in $items) {
        $rel = $item.FullName.Substring($resolvedRoot.Length + 1)
        if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            $errs.Add("${Label}!${rel}: symbolic link / reparse point forbidden.")
            continue
        }
        if ($item.PSIsContainer) { continue }
        $scanned++
        $leafLower = $item.Name.ToLowerInvariant()
        if ($dataSuffixRegex.IsMatch($leafLower)) {
            $errs.Add("${Label}!${rel}: forbidden data file suffix.")
        }
        if ($forbiddenExact -contains $leafLower) {
            $errs.Add("${Label}!${rel}: forbidden filename '$($item.Name)'.")
        }
        foreach ($ext in $forbiddenExt) {
            if ($leafLower.EndsWith($ext)) {
                $errs.Add("${Label}!${rel}: forbidden extension '$ext'.")
                break
            }
        }
        $relLower = $rel.ToLowerInvariant()
        if ($relLower -eq 'periodiq.exe') {
            $hasExe = $true
            foreach ($peErr in (Test-WindowsPeBinary -ExePath $item.FullName -Label "${Label}!periodiq.exe")) {
                $errs.Add($peErr)
            }
        } elseif ($relLower -eq 'sqlite3mc.dll') {
            $hasSqlite = $true
        } elseif ($relLower -eq 'native_assets.json') {
            foreach ($naErr in (Test-NativeAssetsJson -FilePath $item.FullName -Label $Label)) {
                $errs.Add($naErr)
            }
        } elseif ($relLower.EndsWith($bundledNoticeRel)) {
            $hasBundledNotice = $true
            $txt = Get-Content -Path $item.FullName -Raw -Encoding UTF8
            foreach ($tok in $mandatoryTokens) {
                if (-not $txt.Contains([string]$tok)) {
                    $errs.Add("${Label}!${rel}: missing mandatory notice token '$tok'.")
                }
            }
        } elseif ($relLower.EndsWith('\notices.z') -or $relLower -eq 'notices.z') {
            $hasNoticesZ = ($item.Length -gt 0)
        }
    }

    foreach ($reqRoot in @('LICENSE', 'NOTICE', $noticeRootName)) {
        $p = Join-Path $resolvedRoot $reqRoot
        if (-not (Test-Path $p -PathType Leaf) -or (Get-Item $p).Length -eq 0) {
            $errs.Add("${Label}: missing or empty root file '$reqRoot'.")
        }
    }
    $noticeBrandPath = Join-Path $resolvedRoot 'NOTICE'
    if (Test-Path $noticeBrandPath -PathType Leaf) {
        $brandTxt = Get-Content -Path $noticeBrandPath -Raw -Encoding UTF8
        if (-not $brandTxt.Contains($noticeRootName)) {
            $errs.Add("${Label}: root NOTICE must reference '$noticeRootName'.")
        }
    }
    $thirdPartyPath = Join-Path $resolvedRoot $noticeRootName
    if (Test-Path $thirdPartyPath -PathType Leaf) {
        $tpTxt = Get-Content -Path $thirdPartyPath -Raw -Encoding UTF8
        foreach ($tok in $mandatoryTokens) {
            if (-not $tpTxt.Contains([string]$tok)) {
                $errs.Add("${Label}!${noticeRootName}: missing mandatory notice token '$tok'.")
            }
        }
    }

    if (-not $hasExe) { $errs.Add("${Label}: missing periodiq.exe.") }
    if (-not $hasSqlite) { $errs.Add("${Label}: missing sqlite3mc.dll.") }
    if (-not $hasBundledNotice) { $errs.Add("${Label}: missing bundled '$bundledNoticeRel'.") }
    if (-not $hasNoticesZ) { $errs.Add("${Label}: missing or empty NOTICES.Z.") }

    if ($errs.Count -gt 0) {
        Write-Host "[verify_windows_release] FAIL ($($errs.Count) violation(s)) on $Label" -ForegroundColor Red
        foreach ($e in $errs) { Write-Host "  - $e" -ForegroundColor Red }
        return $false
    }
    Write-Host "[verify_windows_release] PASS $Label scanned=$scanned hits=0" -ForegroundColor Green
    return $true
}

$allOk = $true
if (-not [string]::IsNullOrWhiteSpace($WindowsDir)) {
    if (-not (Test-Path $WindowsDir -PathType Container)) {
        throw "Windows release directory not found: $WindowsDir"
    }
    if (-not (Test-WindowsReleaseFolder -RootDir $WindowsDir -Label (Split-Path $WindowsDir -Leaf))) {
        $allOk = $false
    }
}

if (-not [string]::IsNullOrWhiteSpace($WindowsZip)) {
    if (-not (Test-Path $WindowsZip -PathType Leaf)) {
        throw "Windows release ZIP not found: $WindowsZip"
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $tmpExtract = Join-Path ([System.IO.Path]::GetTempPath()) ("piq_win_verify_" + [Guid]::NewGuid().ToString('N'))
    try {
        $zip = [System.IO.Compression.ZipFile]::OpenRead((Resolve-Path $WindowsZip).Path)
        try {
            [int64]$totalBytes = 0
            foreach ($entry in $zip.Entries) {
                $totalBytes += $entry.Length
                if ($totalBytes -gt $maxUncompressed) {
                    throw "Windows ZIP exceeds max uncompressed size cap ($maxUncompressed bytes)."
                }
                $unixType = (($entry.ExternalAttributes -shr 16) -band 0xF000)
                if ($unixType -eq 0xA000) {
                    throw "Windows ZIP contains forbidden symlink entry: $($entry.FullName)"
                }
            }
        } finally {
            $zip.Dispose()
        }
        [System.IO.Compression.ZipFile]::ExtractToDirectory((Resolve-Path $WindowsZip).Path, $tmpExtract)
        if (-not (Test-WindowsReleaseFolder -RootDir $tmpExtract -Label (Split-Path $WindowsZip -Leaf))) {
            $allOk = $false
        }
    } finally {
        if (Test-Path $tmpExtract) {
            Remove-Item -Path $tmpExtract -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

if (-not $allOk) {
    exit 1
}
exit 0
