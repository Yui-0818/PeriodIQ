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
$requiredDepLoadFlags = 0x0A00
if ($null -ne $policy.windows.PSObject.Properties['requiredPeDependentLoadFlags']) {
    $requiredDepLoadFlags = [int]$policy.windows.requiredPeDependentLoadFlags
}
$forbiddenPathRegexes = @($policy.windows.forbiddenPathPatterns | ForEach-Object { [regex]::new($_, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) })
$binaryPathRegexes = @(
    [regex]::new('(?<![A-Za-z0-9_])[A-Za-z]:/[A-Za-z0-9._-]{2,}/', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase),
    [regex]::new('(?<![A-Za-z0-9_])[A-Za-z]:\\[A-Za-z0-9._-]{2,}\\', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
)
$latin1Encoding = [System.Text.Encoding]::GetEncoding(28591)
$dataSuffixRegex = [regex]::new('\.(db|db-wal|db-shm|db-journal|sqlite|sqlite3|bak)$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)

function Test-ZipSlipEntryPath {
    param([Parameter(Mandatory = $true)][string]$EntryName)
    if ([string]::IsNullOrEmpty($EntryName)) { return $true }
    if ($EntryName.IndexOf([char]0) -ge 0) { return $true }
    $norm = $EntryName.Replace('\', '/')
    if ($norm.StartsWith('/')) { return $true }
    if ($norm -match '^[A-Za-z]:') { return $true }
    foreach ($seg in $norm.Split('/')) {
        if ($seg -eq '..') { return $true }
    }
    return $false
}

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
        $naProp = $obj.PSObject.Properties['native-assets']
        if ($null -eq $naProp -or $null -eq $naProp.Value) {
            $errs.Add("${Label}: native_assets.json missing 'native-assets' object.")
            return $errs
        }
        $winProp = $naProp.Value.PSObject.Properties['windows_x64']
        if ($null -eq $winProp -or $null -eq $winProp.Value) {
            $errs.Add("${Label}: native_assets.json missing 'windows_x64' mapping.")
            return $errs
        }
        $sqProp = $winProp.Value.PSObject.Properties['package:sqlite3/src/ffi/libsqlite3.g.dart']
        if ($null -eq $sqProp -or $null -eq $sqProp.Value -or $sqProp.Value.Count -lt 2) {
            $errs.Add("${Label}: native_assets.json missing sqlite3 native-asset target entry.")
            return $errs
        }
        $target = [string]$sqProp.Value[1]
        if ($target -ne 'sqlite3mc.dll') {
            $errs.Add("${Label}: native_assets.json sqlite3 target must be relative 'sqlite3mc.dll' (got '$target').")
        }
    } catch {
        $errs.Add("${Label}: native_assets.json invalid JSON ($($_.Exception.Message)).")
    }
    return $errs
}

function Test-WindowsBinaryStrings {
    param(
        [Parameter(Mandatory = $true)][byte[]]$Bytes,
        [Parameter(Mandatory = $true)][string]$Label
    )
    $errs = New-Object System.Collections.Generic.List[string]
    $needles = New-Object System.Collections.Generic.List[string]
    foreach ($s in $forbiddenBinStrings) { $needles.Add([string]$s) }
    $needles.Add('my_project')
    $needles.Add('/Users/')
    $needles.Add('/home/')
    foreach ($n in $needles) {
        $asciiBytes = [System.Text.Encoding]::ASCII.GetBytes($n)
        $utf16Bytes = [System.Text.Encoding]::Unicode.GetBytes($n)
        if ((Find-BytePattern -Haystack $Bytes -Needle $asciiBytes -CaseInsensitiveAscii) -ne -1) {
            $errs.Add("${Label}: binary contains forbidden ASCII string '$n'.")
        }
        if ((Find-BytePattern -Haystack $Bytes -Needle $utf16Bytes -CaseInsensitiveUtf16Le) -ne -1) {
            $errs.Add("${Label}: binary contains forbidden UTF-16LE string '$n'.")
        }
    }

    $asciiStr = $latin1Encoding.GetString($Bytes)
    $evenLen = $Bytes.Length - ($Bytes.Length % 2)
    $utf16Even = if ($evenLen -ge 2) { [System.Text.Encoding]::Unicode.GetString($Bytes, 0, $evenLen) } else { '' }
    $oddLen = if ($Bytes.Length -gt 1) { ($Bytes.Length - 1) - (($Bytes.Length - 1) % 2) } else { 0 }
    $utf16Odd = if ($oddLen -ge 2) { [System.Text.Encoding]::Unicode.GetString($Bytes, 1, $oddLen) } else { '' }
    foreach ($rx in $binaryPathRegexes) {
        $ma = $rx.Match($asciiStr)
        if ($ma.Success) {
            $errs.Add("${Label}: binary contains forbidden ASCII build-host path '$($ma.Value)'.")
        }
        $mu = $rx.Match($utf16Even)
        if (-not $mu.Success) { $mu = $rx.Match($utf16Odd) }
        if ($mu.Success) {
            $errs.Add("${Label}: binary contains forbidden UTF-16LE build-host path '$($mu.Value)'.")
        }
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
    $numSections = [BitConverter]::ToUInt16($bytes, [int]$peOffset + 6)
    $sizeOfOptHeader = [BitConverter]::ToUInt16($bytes, [int]$peOffset + 20)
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

    # WIN-009: Assert PE Load Config Directory DependentLoadFlags includes /DEPENDENTLOADFLAG:0xA00.
    $numRvaOffset = if ($magic -eq 0x020B) { $optOffset + 108 } else { $optOffset + 92 }
    $dataDirOffset = if ($magic -eq 0x020B) { $optOffset + 112 } else { $optOffset + 96 }
    $depFieldOffset = if ($magic -eq 0x020B) { 0x4E } else { 0x36 }
    if ($dataDirOffset + (11 * 8) -gt $bytes.Length) {
        $errs.Add("${Label}: PE Optional Header too small to contain Load Config DataDirectory[10].")
    } else {
        $numRva = [BitConverter]::ToUInt32($bytes, $numRvaOffset)
        if ($numRva -le 10) {
            $errs.Add("${Label}: PE DataDirectory count ($numRva) omits Load Config Directory.")
        } else {
            $lcRva = [BitConverter]::ToUInt32($bytes, $dataDirOffset + (10 * 8))
            $lcSize = [BitConverter]::ToUInt32($bytes, $dataDirOffset + (10 * 8) + 4)
            if ($lcRva -eq 0 -or $lcSize -lt ($depFieldOffset + 2)) {
                $errs.Add("${Label}: PE Load Config Directory missing or too small for DependentLoadFlags (rva=0x$($lcRva.ToString('X')), size=$lcSize).")
            } else {
                $secTableOff = $optOffset + $sizeOfOptHeader
                $lcFileOff = -1
                $lcSecEnd = -1
                for ($si = 0; $si -lt $numSections; $si++) {
                    $sh = $secTableOff + ($si * 40)
                    if ($sh + 40 -gt $bytes.Length) { break }
                    $vAddr = [BitConverter]::ToUInt32($bytes, $sh + 12)
                    $rawSize = [BitConverter]::ToUInt32($bytes, $sh + 16)
                    $rawPtr = [BitConverter]::ToUInt32($bytes, $sh + 20)
                    if ($rawSize -gt 0 -and $lcRva -ge $vAddr -and $lcRva -lt ($vAddr + $rawSize)) {
                        $lcFileOff = [int64]$rawPtr + ([int64]$lcRva - [int64]$vAddr)
                        $lcSecEnd = [int64]$rawPtr + [int64]$rawSize
                        break
                    }
                }
                if ($lcFileOff -lt 0 -or ($lcFileOff + $depFieldOffset + 2) -gt $lcSecEnd -or ($lcFileOff + $depFieldOffset + 2) -gt $bytes.Length) {
                    $errs.Add("${Label}: PE Load Config RVA 0x$($lcRva.ToString('X')) could not be mapped within section raw bounds.")
                } else {
                    $structSize = [BitConverter]::ToUInt32($bytes, [int]$lcFileOff)
                    if ($structSize -lt ($depFieldOffset + 2)) {
                        $errs.Add("${Label}: PE Load Config Size ($structSize) does not cover DependentLoadFlags.")
                    } else {
                        $depLoadFlags = [BitConverter]::ToUInt16($bytes, [int]$lcFileOff + $depFieldOffset)
                        $depOk = (($depLoadFlags -band $requiredDepLoadFlags) -eq $requiredDepLoadFlags)
                        Write-Host "  PE DependentLoadFlags: 0x$($depLoadFlags.ToString('X4')) (required mask 0x$($requiredDepLoadFlags.ToString('X4')) => $depOk)"
                        if (-not $depOk) {
                            $errs.Add("${Label}: PE Load Config DependentLoadFlags (0x$($depLoadFlags.ToString('X4'))) missing required /DEPENDENTLOADFLAG:0x$($requiredDepLoadFlags.ToString('X4')).")
                        }
                    }
                }
            }
        }
    }

    # Scan binary for test-isolation macros, keystore refs, and build-machine path leaks (ASCII + UTF-16LE).
    foreach ($strErr in (Test-WindowsBinaryStrings -Bytes $bytes -Label $Label)) {
        $errs.Add($strErr)
    }

    $vi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($ExePath)
    if ($vi.ProductName -cne 'PeriodIQ') {
        $errs.Add("${Label}: PE ProductName must be exact-case 'PeriodIQ' (got '$($vi.ProductName)').")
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
    $hasNativeAssets = $false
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
            $dllBytes = [System.IO.File]::ReadAllBytes($item.FullName)
            foreach ($strErr in (Test-WindowsBinaryStrings -Bytes $dllBytes -Label "${Label}!sqlite3mc.dll")) {
                $errs.Add($strErr)
            }
        } elseif ($relLower -eq 'data\app.so' -or $relLower -eq 'data/app.so') {
            $appSoBytes = [System.IO.File]::ReadAllBytes($item.FullName)
            foreach ($strErr in (Test-WindowsBinaryStrings -Bytes $appSoBytes -Label "${Label}!data/app.so")) {
                $errs.Add($strErr)
            }
        } elseif ($relLower -eq 'native_assets.json') {
            $hasNativeAssets = $true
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
    if (-not $hasNativeAssets) { $errs.Add("${Label}: missing mandatory native_assets.json.") }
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
        New-Item -Path $tmpExtract -ItemType Directory -Force | Out-Null
        $zip = [System.IO.Compression.ZipFile]::OpenRead((Resolve-Path $WindowsZip).Path)
        try {
            [int64]$declaredTotalBytes = 0
            [int64]$actualTotalBytes = 0
            $fullExtractRoot = [System.IO.Path]::GetFullPath($tmpExtract).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
            $copyBuf = New-Object byte[] (64 * 1024)
            foreach ($entry in $zip.Entries) {
                if (Test-ZipSlipEntryPath -EntryName $entry.FullName) {
                    throw "Windows ZIP contains forbidden zip-slip / rooted entry: $($entry.FullName)"
                }
                $destPath = [System.IO.Path]::GetFullPath((Join-Path $tmpExtract $entry.FullName))
                if (-not $destPath.StartsWith($fullExtractRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
                    throw "Windows ZIP entry escapes extraction root: $($entry.FullName)"
                }
                $unixType = (($entry.ExternalAttributes -shr 16) -band 0xF000)
                if ($unixType -eq 0xA000) {
                    throw "Windows ZIP contains forbidden symlink entry: $($entry.FullName)"
                }
                $declaredTotalBytes += $entry.Length
                if ($declaredTotalBytes -gt $maxUncompressed) {
                    throw "Windows ZIP exceeds max uncompressed size cap ($maxUncompressed bytes)."
                }
                if ($entry.FullName.EndsWith('/') -or $entry.FullName.EndsWith('\')) {
                    New-Item -Path $destPath -ItemType Directory -Force | Out-Null
                    continue
                }
                $parentDir = Split-Path -Path $destPath -Parent
                if ($parentDir -and -not (Test-Path $parentDir)) {
                    New-Item -Path $parentDir -ItemType Directory -Force | Out-Null
                }
                $inStream = $entry.Open()
                try {
                    $outStream = [System.IO.File]::Open($destPath, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
                    try {
                        while ($true) {
                            $n = $inStream.Read($copyBuf, 0, $copyBuf.Length)
                            if ($n -le 0) { break }
                            $actualTotalBytes += $n
                            if ($actualTotalBytes -gt $maxUncompressed) {
                                throw "Windows ZIP entry '$($entry.FullName)' exceeds max uncompressed size cap ($maxUncompressed bytes) during streaming extract."
                            }
                            $outStream.Write($copyBuf, 0, $n)
                        }
                    } finally {
                        $outStream.Dispose()
                    }
                } finally {
                    $inStream.Dispose()
                }
            }
        } finally {
            $zip.Dispose()
        }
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
