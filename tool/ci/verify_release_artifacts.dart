// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:periodiq/core/sha256_pure.dart';

/// Dual-Platform Privacy Gate v3 (Rules R1-R12) release artifact verifier,
/// `SHA256SUMS.txt` generator/verifier, and poisoned-fixture `--self-test`.
///
/// Zero external package dependencies (uses `dart:io` + `Sha256Pure`).
/// Never embeds hardcoded machine-specific paths.
void main(List<String> args) {
  try {
    final _CliOptions opts = _CliOptions.parse(args);
    final Directory repoRoot = _resolveRepoRoot(opts.repoRoot);
    final File policyFile = opts.policyPath != null
        ? File(opts.policyPath!)
        : File(_join(repoRoot.path, 'tool/ci/privacy_gate_policy.json'));
    if (!policyFile.existsSync()) {
      throw _GateFailure('Policy manifest missing: ${policyFile.path}');
    }
    final _ReleasePolicy policy =
        _ReleasePolicy.fromJson(policyFile.readAsStringSync());

    if (opts.selfTest) {
      _runSelfTests(repoRoot, policy);
      return;
    }

    final _PubspecVersion pubVer = _readPubspecVersion(repoRoot);
    final List<String> violations = <String>[];
    final List<File> allArtifactFiles = <File>[];

    for (final String apkPath in opts.apkPaths) {
      final File f = File(apkPath);
      if (!f.existsSync()) {
        violations.add('Missing APK artifact: $apkPath');
        continue;
      }
      allArtifactFiles.add(f);
      violations.addAll(
        _verifyAndroidApk(
          apkFile: f,
          policy: policy,
          pubVer: pubVer,
          sdkDir: opts.sdkDir,
          buildToolsVersion: opts.buildToolsVersion,
        ),
      );
    }

    for (final String aabPath in opts.aabPaths) {
      final File f = File(aabPath);
      if (!f.existsSync()) {
        violations.add('Missing AAB artifact: $aabPath');
        continue;
      }
      allArtifactFiles.add(f);
      violations.addAll(
        _verifyAndroidAab(
          aabFile: f,
          policy: policy,
          bundletoolJar: opts.bundletoolJar,
        ),
      );
    }

    for (final String zipPath in opts.windowsZipPaths) {
      final File f = File(zipPath);
      if (!f.existsSync()) {
        violations.add('Missing Windows ZIP artifact: $zipPath');
        continue;
      }
      allArtifactFiles.add(f);
      violations.addAll(_verifyWindowsZip(zipFile: f, policy: policy));
    }

    if (opts.windowsDir != null) {
      final Directory d = Directory(opts.windowsDir!);
      if (!d.existsSync()) {
        violations.add('Missing Windows release dir: ${opts.windowsDir}');
      } else {
        violations.addAll(_verifyWindowsDir(dir: d, policy: policy));
      }
    }

    if (opts.generateSumsPath != null) {
      if (allArtifactFiles.isEmpty) {
        throw const _GateFailure(
          '--generate-sums requires at least one --apk, --aab, or --windows-zip artifact.',
        );
      }
      if (violations.isNotEmpty) {
        throw _GateFailure(
          'Refusing to emit SHA256SUMS.txt because Privacy Gate v3 failed:\n'
          '${violations.map((String v) => '  - $v').join('\n')}',
        );
      }
      final File outFile = File(opts.generateSumsPath!);
      _generateSha256Sums(
        outFile: outFile,
        artifacts: allArtifactFiles,
        repoRoot: repoRoot,
        policy: policy,
        pubVer: pubVer,
        allowDirtyHead: opts.allowDirtyHead,
      );
      stdout.writeln(
        '[Gate 4B / R12] Generated ${outFile.path} for ${allArtifactFiles.length} artifact(s).',
      );
    }

    if (opts.verifySumsPath != null) {
      final File sumsFile = File(opts.verifySumsPath!);
      violations.addAll(
        _verifySha256Sums(
          sumsFile: sumsFile,
          artifactsDir: sumsFile.parent,
          repoRoot: repoRoot,
          allowHeadMismatch: opts.allowDirtyHead,
        ),
      );
    }

    if (allArtifactFiles.isEmpty &&
        opts.windowsDir == null &&
        opts.verifySumsPath == null) {
      throw const _GateFailure(
        'No artifacts specified. Use --self-test, --apk, --aab, --windows-zip, --windows-dir, or --verify-sums.',
      );
    }

    if (violations.isNotEmpty) {
      stderr.writeln(
        '[Gate 4B / Privacy Gate v3] FAIL (${violations.length} violation(s)):',
      );
      for (final String v in violations) {
        stderr.writeln('  - $v');
      }
      exitCode = 1;
      return;
    }

    stdout.writeln(
      '[Gate 4B / Privacy Gate v3] PASS artifacts=${allArtifactFiles.length} '
      'windowsDir=${opts.windowsDir != null ? 'checked' : 'none'} violations=0',
    );
  } on _GateFailure catch (e) {
    stderr.writeln('[Gate 4B / Privacy Gate v3] FAIL: ${e.message}');
    exitCode = 1;
  } catch (e, st) {
    stderr.writeln('[Gate 4B / Privacy Gate v3] ERROR: $e\n$st');
    exitCode = 1;
  }
}

final class _GateFailure implements Exception {
  const _GateFailure(this.message);
  final String message;
}

final class _CliOptions {
  const _CliOptions({
    required this.selfTest,
    required this.repoRoot,
    required this.policyPath,
    required this.apkPaths,
    required this.aabPaths,
    required this.windowsZipPaths,
    required this.windowsDir,
    required this.sdkDir,
    required this.buildToolsVersion,
    required this.bundletoolJar,
    required this.generateSumsPath,
    required this.verifySumsPath,
    required this.allowDirtyHead,
  });

  final bool selfTest;
  final String? repoRoot;
  final String? policyPath;
  final List<String> apkPaths;
  final List<String> aabPaths;
  final List<String> windowsZipPaths;
  final String? windowsDir;
  final String? sdkDir;
  final String? buildToolsVersion;
  final String? bundletoolJar;
  final String? generateSumsPath;
  final String? verifySumsPath;
  final bool allowDirtyHead;

  static _CliOptions parse(List<String> args) {
    bool selfTest = false;
    bool allowDirtyHead = false;
    String? repoRoot;
    String? policyPath;
    final List<String> apks = <String>[];
    final List<String> aabs = <String>[];
    final List<String> winZips = <String>[];
    String? winDir;
    String? sdkDir;
    String? buildToolsVersion;
    String? bundletoolJar;
    String? genSums;
    String? verifySums;

    String takeValue(int idx, String flag) {
      if (idx + 1 >= args.length) {
        throw _GateFailure('Missing value for flag $flag');
      }
      return args[idx + 1];
    }

    for (int i = 0; i < args.length; i++) {
      final String a = args[i];
      switch (a) {
        case '--self-test':
          selfTest = true;
        case '--allow-dirty-head':
          allowDirtyHead = true;
        case '--repo-root':
          repoRoot = takeValue(i, a);
          i++;
        case '--policy':
          policyPath = takeValue(i, a);
          i++;
        case '--apk':
          apks.add(takeValue(i, a));
          i++;
        case '--aab':
          aabs.add(takeValue(i, a));
          i++;
        case '--windows-zip':
          winZips.add(takeValue(i, a));
          i++;
        case '--windows-dir':
          winDir = takeValue(i, a);
          i++;
        case '--sdk-dir':
          sdkDir = takeValue(i, a);
          i++;
        case '--build-tools-version':
          buildToolsVersion = takeValue(i, a);
          i++;
        case '--bundletool-jar':
          bundletoolJar = takeValue(i, a);
          i++;
        case '--generate-sums':
          genSums = takeValue(i, a);
          i++;
        case '--verify-sums':
          verifySums = takeValue(i, a);
          i++;
        default:
          throw _GateFailure('Unknown argument: $a');
      }
    }

    return _CliOptions(
      selfTest: selfTest,
      repoRoot: repoRoot,
      policyPath: policyPath,
      apkPaths: apks,
      aabPaths: aabs,
      windowsZipPaths: winZips,
      windowsDir: winDir,
      sdkDir: sdkDir,
      buildToolsVersion: buildToolsVersion,
      bundletoolJar: bundletoolJar,
      generateSumsPath: genSums,
      verifySumsPath: verifySums,
      allowDirtyHead: allowDirtyHead,
    );
  }
}

final class _PubspecVersion {
  const _PubspecVersion({required this.name, required this.buildNumber});
  final String name;
  final int buildNumber;
}

final class _ReleasePolicy {
  const _ReleasePolicy({
    required this.androidAppId,
    required this.pinnedCertSha256,
    required this.requireV2,
    required this.requireV3,
    required this.forbidV1,
    required this.requirePageAlignmentBytes,
    required this.abiVersionCodeBases,
    required this.androidPermissionAllowlist,
    required this.androidRequiredAppAttrs,
    required this.androidNonExportedComponents,
    required this.androidExcludedBackupDomains,
    required this.androidForbiddenArchiveEntries,
    required this.requiredPeDllCharacteristics,
    required this.windowsForbiddenBinaryStrings,
    required this.windowsForbiddenPathPatterns,
    required this.forbiddenExactNamesLower,
    required this.forbiddenExtensionsLower,
    required this.maxArchiveUncompressedBytes,
    required this.noticeRootFile,
    required this.noticeBundledAssetPath,
    required this.noticeMandatoryTokens,
  });

  final String androidAppId;
  final String pinnedCertSha256;
  final bool requireV2;
  final bool requireV3;
  final bool forbidV1;
  final int requirePageAlignmentBytes;
  final Map<String, int> abiVersionCodeBases;
  final Set<String> androidPermissionAllowlist;
  final Map<String, String> androidRequiredAppAttrs;
  final List<String> androidNonExportedComponents;
  final Set<String> androidExcludedBackupDomains;
  final Set<String> androidForbiddenArchiveEntries;
  final Map<String, int> requiredPeDllCharacteristics;
  final List<String> windowsForbiddenBinaryStrings;
  final List<RegExp> windowsForbiddenPathPatterns;
  final Set<String> forbiddenExactNamesLower;
  final Set<String> forbiddenExtensionsLower;
  final int maxArchiveUncompressedBytes;
  final String noticeRootFile;
  final String noticeBundledAssetPath;
  final List<String> noticeMandatoryTokens;

  factory _ReleasePolicy.fromJson(String raw) {
    final Map<String, dynamic> root = jsonDecode(raw) as Map<String, dynamic>;
    final Map<String, dynamic> android =
        root['android'] as Map<String, dynamic>;
    final Map<String, dynamic> windows =
        root['windows'] as Map<String, dynamic>;
    final Map<String, dynamic> forbidden =
        root['forbiddenFiles'] as Map<String, dynamic>;
    final Map<String, dynamic> notices =
        root['notices'] as Map<String, dynamic>;

    List<String> strList(Object? v) =>
        (v as List<dynamic>).map((dynamic e) => e as String).toList();

    final String appId = android['applicationId'] as String;
    final Map<String, int> abiBases =
        (android['abiVersionCodeBases'] as Map<String, dynamic>).map(
      (String k, dynamic v) => MapEntry<String, int>(k, (v as num).toInt()),
    );
    final Map<String, String> reqAppAttrs =
        (android['requiredApplicationAttributes'] as Map<String, dynamic>).map(
      (String k, dynamic v) => MapEntry<String, String>(k, v as String),
    );
    final Map<String, int> peFlags =
        (windows['requiredPeDllCharacteristics'] as Map<String, dynamic>).map(
      (String k, dynamic v) => MapEntry<String, int>(k, (v as num).toInt()),
    );

    return _ReleasePolicy(
      androidAppId: appId,
      pinnedCertSha256:
          (android['pinnedSigningCertSha256'] as String).toLowerCase(),
      requireV2: android['requireV2Signing'] as bool,
      requireV3: android['requireV3Signing'] as bool,
      forbidV1: android['forbidV1Signing'] as bool,
      requirePageAlignmentBytes:
          (android['requirePageAlignmentBytes'] as num).toInt(),
      abiVersionCodeBases: abiBases,
      androidPermissionAllowlist: strList(android['permissionAllowlist'])
          .map((String p) => p.replaceAll(r'${applicationId}', appId))
          .toSet(),
      androidRequiredAppAttrs: reqAppAttrs,
      androidNonExportedComponents:
          strList(android['requiredNonExportedComponents']),
      androidExcludedBackupDomains:
          strList(android['requiredExcludedBackupDomains']).toSet(),
      androidForbiddenArchiveEntries: strList(android['forbiddenArchiveEntries'])
          .map((String s) => s.toLowerCase())
          .toSet(),
      requiredPeDllCharacteristics: peFlags,
      windowsForbiddenBinaryStrings: strList(windows['forbiddenBinaryStrings']),
      windowsForbiddenPathPatterns: strList(windows['forbiddenPathPatterns'])
          .map((String p) => RegExp(p, caseSensitive: false))
          .toList(),
      forbiddenExactNamesLower: strList(forbidden['exactNamesLowercase'])
          .map((String s) => s.toLowerCase())
          .toSet(),
      forbiddenExtensionsLower: strList(forbidden['extensionsLowercase'])
          .map((String s) => s.toLowerCase())
          .toSet(),
      maxArchiveUncompressedBytes:
          (forbidden['archiveMaxUncompressedBytes'] as num).toInt(),
      noticeRootFile: notices['rootFile'] as String,
      noticeBundledAssetPath: notices['bundledAssetPath'] as String,
      noticeMandatoryTokens: strList(notices['mandatoryTokens']),
    );
  }
}

final RegExp _dataSuffixRegex = RegExp(
  r'\.(db|db-wal|db-shm|db-journal|sqlite|sqlite3|bak)$',
  caseSensitive: false,
);

final List<List<Uint8List>> _backupKeysets = <List<Uint8List>>[
  <Uint8List>[
    Uint8List.fromList(utf8.encode('"period_start"')),
    Uint8List.fromList(utf8.encode('"predicted_date"')),
    Uint8List.fromList(utf8.encode('"model_params"')),
  ],
  <Uint8List>[
    Uint8List.fromList(utf8.encode('"cycles"')),
    Uint8List.fromList(utf8.encode('"predictions"')),
    Uint8List.fromList(utf8.encode('"exported_at"')),
  ],
];

// ---------------------------------------------------------------------------
// R1-R8: Shared Archive & File Hygiene Engine
// ---------------------------------------------------------------------------

final class _ZipEntryData {
  const _ZipEntryData({
    required this.name,
    required this.isDirectory,
    required this.isSymlink,
    required this.uncompressedBytes,
  });

  final String name;
  final bool isDirectory;
  final bool isSymlink;
  final Uint8List uncompressedBytes;
}

List<_ZipEntryData> _readZipArchive(
  Uint8List zipBytes, {
  required int maxTotalUncompressed,
  required String label,
}) {
  if (zipBytes.length < 22) {
    throw _GateFailure('$label: archive too small to be a valid ZIP.');
  }
  final ByteData bd = ByteData.sublistView(zipBytes);

  // Locate End of Central Directory (EOCD) signature 0x06054b50 from tail.
  final int minEocdOffset =
      zipBytes.length > 65557 ? zipBytes.length - 65557 : 0;
  int eocdOffset = -1;
  for (int i = zipBytes.length - 22; i >= minEocdOffset; i--) {
    if (bd.getUint32(i, Endian.little) == 0x06054b50) {
      eocdOffset = i;
      break;
    }
  }
  if (eocdOffset == -1) {
    throw _GateFailure('$label: missing ZIP EOCD record.');
  }

  final int totalEntries = bd.getUint16(eocdOffset + 10, Endian.little);
  final int cdSize = bd.getUint32(eocdOffset + 12, Endian.little);
  final int cdOffset = bd.getUint32(eocdOffset + 16, Endian.little);
  if (cdOffset + cdSize > zipBytes.length) {
    throw _GateFailure('$label: corrupt ZIP central directory bounds.');
  }

  final List<_ZipEntryData> entries = <_ZipEntryData>[];
  int cursor = cdOffset;
  int totalUncompressed = 0;

  for (int i = 0; i < totalEntries; i++) {
    if (cursor + 46 > zipBytes.length ||
        bd.getUint32(cursor, Endian.little) != 0x02014b50) {
      throw _GateFailure('$label: corrupt ZIP central directory entry #$i.');
    }
    final int versionMadeBy = bd.getUint16(cursor + 4, Endian.little);
    final int method = bd.getUint16(cursor + 10, Endian.little);
    final int compressedSize = bd.getUint32(cursor + 20, Endian.little);
    final int uncompressedSize = bd.getUint32(cursor + 24, Endian.little);
    final int nameLen = bd.getUint16(cursor + 28, Endian.little);
    final int extraLen = bd.getUint16(cursor + 30, Endian.little);
    final int commentLen = bd.getUint16(cursor + 32, Endian.little);
    final int externalAttrs = bd.getUint32(cursor + 38, Endian.little);
    final int localHeaderOffset = bd.getUint32(cursor + 42, Endian.little);

    final int nameStart = cursor + 46;
    final int nameEnd = nameStart + nameLen;
    if (nameEnd + extraLen + commentLen > zipBytes.length) {
      throw _GateFailure('$label: ZIP entry name out of bounds.');
    }
    final String name =
        utf8.decode(zipBytes.sublist(nameStart, nameEnd), allowMalformed: true);
    cursor = nameEnd + extraLen + commentLen;

    // Detect POSIX symlink mode (0xA000) when made-by OS is Unix (3).
    final int unixType = (externalAttrs >> 16) & 0xF000;
    final bool isUnix = (versionMadeBy >> 8) == 3;
    final bool isSymlink = unixType == 0xA000 && (isUnix || externalAttrs != 0);
    final bool isDirectory = name.endsWith('/') || name.endsWith(r'\');

    totalUncompressed += uncompressedSize;
    if (totalUncompressed > maxTotalUncompressed) {
      throw _GateFailure(
        '$label: archive exceeds max uncompressed cap ($maxTotalUncompressed bytes).',
      );
    }

    if (isDirectory || isSymlink) {
      entries.add(
        _ZipEntryData(
          name: name,
          isDirectory: isDirectory,
          isSymlink: isSymlink,
          uncompressedBytes: Uint8List(0),
        ),
      );
      continue;
    }

    if (localHeaderOffset + 30 > zipBytes.length ||
        bd.getUint32(localHeaderOffset, Endian.little) != 0x04034b50) {
      throw _GateFailure('$label: corrupt local file header for "$name".');
    }
    final int localNameLen = bd.getUint16(localHeaderOffset + 26, Endian.little);
    final int localExtraLen =
        bd.getUint16(localHeaderOffset + 28, Endian.little);
    final int dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen;
    final int dataEnd = dataStart + compressedSize;
    if (dataEnd > zipBytes.length) {
      throw _GateFailure('$label: entry "$name" payload out of bounds.');
    }
    final Uint8List rawPayload = zipBytes.sublist(dataStart, dataEnd);
    final Uint8List decoded;
    if (method == 0) {
      decoded = rawPayload;
    } else if (method == 8) {
      decoded = Uint8List.fromList(ZLibCodec(raw: true).decode(rawPayload));
    } else {
      throw _GateFailure(
        '$label: unsupported ZIP compression method $method for "$name".',
      );
    }
    if (decoded.length > maxTotalUncompressed) {
      throw _GateFailure('$label: entry "$name" exceeds max size cap.');
    }
    entries.add(
      _ZipEntryData(
        name: name,
        isDirectory: false,
        isSymlink: false,
        uncompressedBytes: decoded,
      ),
    );
  }
  return entries;
}

List<String> _scanArchiveEntriesForForbiddenContent({
  required String containerLabel,
  required List<_ZipEntryData> entries,
  required _ReleasePolicy policy,
  required bool checkAndroidForbiddenEntries,
}) {
  final List<String> hits = <String>[];
  for (final _ZipEntryData entry in entries) {
    final String norm = entry.name.replaceAll('\\', '/');
    final String normLower = norm.toLowerCase();
    final String leafLower = _basename(norm).toLowerCase();

    if (entry.isSymlink) {
      hits.add('$containerLabel!$norm (symbolic link forbidden in release)');
      continue;
    }
    if (entry.isDirectory) continue;

    if (checkAndroidForbiddenEntries &&
        (policy.androidForbiddenArchiveEntries.contains(normLower) ||
            policy.androidForbiddenArchiveEntries.contains(leafLower))) {
      hits.add('$containerLabel!$norm (forbidden release archive entry)');
    }
    final String? nameReason = _classifyFileName(norm, policy);
    if (nameReason != null) {
      hits.add('$containerLabel!$norm ($nameReason)');
    }
    final Uint8List bytes = entry.uncompressedBytes;
    if (_containsBackupKeyset(bytes)) {
      hits.add('$containerLabel!$norm (backup JSON keyset leaked)');
    }
    if (bytes.length >= 22 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
      try {
        final List<_ZipEntryData> nested = _readZipArchive(
          bytes,
          maxTotalUncompressed: policy.maxArchiveUncompressedBytes,
          label: '$containerLabel!$norm',
        );
        hits.addAll(
          _scanArchiveEntriesForForbiddenContent(
            containerLabel: '$containerLabel!$norm',
            entries: nested,
            policy: policy,
            checkAndroidForbiddenEntries: false,
          ),
        );
      } on _GateFailure catch (e) {
        hits.add(e.message);
      }
    }
  }
  return hits;
}

String? _classifyFileName(String path, _ReleasePolicy policy) {
  final String leafLower = _basename(path).toLowerCase();
  if (_dataSuffixRegex.hasMatch(leafLower)) {
    return 'data file suffix';
  }
  if (policy.forbiddenExactNamesLower.contains(leafLower)) {
    return 'forbidden filename ($leafLower)';
  }
  for (final String ext in policy.forbiddenExtensionsLower) {
    if (leafLower.endsWith(ext)) {
      return 'forbidden extension ($ext)';
    }
  }
  return null;
}

bool _containsBackupKeyset(Uint8List haystack) {
  for (final List<Uint8List> keyset in _backupKeysets) {
    bool allFound = true;
    for (final Uint8List needle in keyset) {
      if (_indexOfBytes(haystack, needle) == -1) {
        allFound = false;
        break;
      }
    }
    if (allFound) return true;
  }
  return false;
}

int _indexOfBytes(Uint8List haystack, Uint8List needle) {
  if (needle.isEmpty || haystack.length < needle.length) return -1;
  final int limit = haystack.length - needle.length;
  for (int i = 0; i <= limit; i++) {
    bool ok = true;
    for (int j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return i;
  }
  return -1;
}

int _indexOfAsciiCaseInsensitive(Uint8List haystack, String needle) {
  final List<int> lowerNeedle = needle.toLowerCase().codeUnits;
  if (lowerNeedle.isEmpty || haystack.length < lowerNeedle.length) return -1;
  final int limit = haystack.length - lowerNeedle.length;
  for (int i = 0; i <= limit; i++) {
    bool ok = true;
    for (int j = 0; j < lowerNeedle.length; j++) {
      int b = haystack[i + j];
      if (b >= 65 && b <= 90) b += 32;
      if (b != lowerNeedle[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return i;
  }
  return -1;
}

int _indexOfUtf16LeCaseInsensitive(Uint8List haystack, String needle) {
  final List<int> lowerUnits = needle.toLowerCase().codeUnits;
  final int byteLen = lowerUnits.length * 2;
  if (byteLen == 0 || haystack.length < byteLen) return -1;
  final int limit = haystack.length - byteLen;
  for (int i = 0; i <= limit; i++) {
    bool ok = true;
    for (int j = 0; j < lowerUnits.length; j++) {
      int lo = haystack[i + j * 2];
      final int hi = haystack[i + j * 2 + 1];
      if (hi == 0 && lo >= 65 && lo <= 90) lo += 32;
      final int unit = lo | (hi << 8);
      if (unit != lowerUnits[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return i;
  }
  return -1;
}

// ---------------------------------------------------------------------------
// R9 & R11: Android Manifest / Backup XML / APK / AAB Auditors
// ---------------------------------------------------------------------------

List<String> _verifyAndroidManifestXml({
  required String manifestXml,
  required String sourceLabel,
  required _ReleasePolicy policy,
}) {
  final List<String> violations = <String>[];
  if (RegExp(r'<!(?:DOCTYPE|ENTITY)\b', caseSensitive: false)
      .hasMatch(manifestXml)) {
    violations.add('$sourceLabel: forbidden DOCTYPE/ENTITY declaration in XML.');
    return violations;
  }
  final String cleaned =
      manifestXml.replaceAll(RegExp(r'<!--[\s\S]*?-->'), ' ');

  final RegExp permTag = RegExp(
    r'<uses-permission(?:-sdk-23)?\b([^>]*)>',
    caseSensitive: false,
  );
  for (final Match m in permTag.allMatches(cleaned)) {
    final String? name = _readXmlAttr(m.group(1) ?? '', 'android:name');
    if (name == null || !policy.androidPermissionAllowlist.contains(name)) {
      violations.add(
        '$sourceLabel: disallowed permission "${name ?? '<missing>'}".',
      );
    }
  }

  final List<Match> appMatches =
      RegExp(r'<application\b([^>]*)>', caseSensitive: false)
          .allMatches(cleaned)
          .toList();
  if (appMatches.length != 1) {
    violations.add('$sourceLabel: must contain exactly 1 <application> tag.');
    return violations;
  }
  final String appAttrs = appMatches.first.group(1) ?? '';
  final String? debuggable = _readXmlAttr(appAttrs, 'android:debuggable');
  if (debuggable != null && debuggable.toLowerCase() == 'true') {
    violations.add('$sourceLabel: android:debuggable="true" is forbidden.');
  }
  policy.androidRequiredAppAttrs.forEach((String key, String expected) {
    final String? actual = _readXmlAttr(appAttrs, key);
    if (actual != expected) {
      violations.add(
        '$sourceLabel: <application> must set $key="$expected" (got "$actual").',
      );
    }
  });

  for (final String comp in policy.androidNonExportedComponents) {
    final String fqName =
        comp.startsWith('.') ? '${policy.androidAppId}$comp' : comp;
    final RegExp compTag = RegExp(
      r'<(?:provider|receiver|service|activity)\b([^>]*)>',
      caseSensitive: false,
    );
    bool found = false;
    for (final Match m in compTag.allMatches(cleaned)) {
      final String attrs = m.group(1) ?? '';
      final String? name = _readXmlAttr(attrs, 'android:name');
      if (name == comp || name == fqName) {
        found = true;
        final String? exported = _readXmlAttr(attrs, 'android:exported');
        if (exported?.toLowerCase() != 'false') {
          violations.add(
            '$sourceLabel: component "$name" must set android:exported="false" (got "$exported").',
          );
        }
      }
    }
    if (!found) {
      violations.add('$sourceLabel: missing required component "$comp".');
    }
  }

  return violations;
}

List<String> _verifyBackupXml({
  required String xml,
  required String label,
  required List<String> requiredSections,
  required Set<String> requiredDomains,
}) {
  final List<String> violations = <String>[];
  if (RegExp(r'<!(?:DOCTYPE|ENTITY)\b', caseSensitive: false).hasMatch(xml)) {
    violations.add('$label: forbidden DOCTYPE/ENTITY declaration.');
    return violations;
  }
  final String cleaned = xml.replaceAll(RegExp(r'<!--[\s\S]*?-->'), ' ');
  if (RegExp(r'<include\b', caseSensitive: false).hasMatch(cleaned)) {
    violations.add('$label: <include> tags are forbidden.');
  }
  for (final String section in requiredSections) {
    final Match? secMatch = RegExp(
      '<$section\\b[^>]*>([\\s\\S]*?)</$section>',
      caseSensitive: false,
    ).firstMatch(cleaned);
    if (secMatch == null) {
      violations.add('$label: missing <$section> block.');
      continue;
    }
    final Set<String> excluded = <String>{};
    for (final Match m in RegExp(r'<exclude\b([^>]*)>', caseSensitive: false)
        .allMatches(secMatch.group(1) ?? '')) {
      final String attrs = m.group(1) ?? '';
      final String? domain = _readXmlAttr(attrs, 'domain');
      final String? path = _readXmlAttr(attrs, 'path');
      if (domain != null &&
          domain.isNotEmpty &&
          (path == null || path.isEmpty || path == '.')) {
        excluded.add(domain);
      }
    }
    for (final String req in requiredDomains) {
      if (!excluded.contains(req)) {
        violations.add(
          '$label <$section>: missing <exclude domain="$req" path="."/>.',
        );
      }
    }
  }
  return violations;
}

String? _readXmlAttr(String attrs, String name) {
  final Match? m = RegExp(
    '(?:^|\\s)${RegExp.escape(name)}\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')',
    caseSensitive: false,
  ).firstMatch(attrs);
  if (m == null) return null;
  return m.group(1) ?? m.group(2);
}

List<String> _verifyNoticesEntries({
  required String containerLabel,
  required List<_ZipEntryData> entries,
  required _ReleasePolicy policy,
  required bool requireRootDocs,
}) {
  final List<String> violations = <String>[];
  final String bundledSuffix =
      policy.noticeBundledAssetPath.replaceAll('\\', '/').toLowerCase();
  _ZipEntryData? bundledNotice;
  _ZipEntryData? rootNotice;
  _ZipEntryData? noticesZ;
  _ZipEntryData? rootLicense;
  _ZipEntryData? rootBrandNotice;

  for (final _ZipEntryData e in entries) {
    if (e.isDirectory) continue;
    final String normLower = e.name.replaceAll('\\', '/').toLowerCase();
    if (normLower.endsWith(bundledSuffix)) bundledNotice = e;
    if (normLower == policy.noticeRootFile.toLowerCase()) rootNotice = e;
    if (normLower == 'license') rootLicense = e;
    if (normLower == 'notice') rootBrandNotice = e;
    if (normLower.endsWith('/notices.z') || normLower == 'notices.z') {
      noticesZ = e;
    }
  }

  if (bundledNotice == null) {
    violations.add(
      '$containerLabel: missing bundled "${policy.noticeBundledAssetPath}".',
    );
  } else {
    violations.addAll(
      _verifyNoticeTokens(
        '$containerLabel!${bundledNotice.name}',
        utf8.decode(bundledNotice.uncompressedBytes, allowMalformed: true),
        policy,
      ),
    );
  }

  if (noticesZ == null || noticesZ.uncompressedBytes.isEmpty) {
    violations.add('$containerLabel: missing or empty Flutter NOTICES.Z.');
  }

  if (requireRootDocs) {
    if (rootLicense == null || rootLicense.uncompressedBytes.isEmpty) {
      violations.add('$containerLabel: missing root LICENSE.');
    }
    if (rootBrandNotice == null || rootBrandNotice.uncompressedBytes.isEmpty) {
      violations.add('$containerLabel: missing root NOTICE.');
    } else {
      final String brandText =
          utf8.decode(rootBrandNotice.uncompressedBytes, allowMalformed: true);
      if (!brandText.contains(policy.noticeRootFile)) {
        violations.add(
          '$containerLabel: root NOTICE must reference ${policy.noticeRootFile}.',
        );
      }
    }
    if (rootNotice == null || rootNotice.uncompressedBytes.isEmpty) {
      violations.add('$containerLabel: missing root ${policy.noticeRootFile}.');
    } else {
      violations.addAll(
        _verifyNoticeTokens(
          '$containerLabel!${rootNotice.name}',
          utf8.decode(rootNotice.uncompressedBytes, allowMalformed: true),
          policy,
        ),
      );
    }
  }

  return violations;
}

List<String> _verifyNoticeTokens(
  String label,
  String content,
  _ReleasePolicy policy,
) {
  final List<String> violations = <String>[];
  for (final String token in policy.noticeMandatoryTokens) {
    if (!content.contains(token)) {
      violations.add('$label: missing mandatory notice token "$token".');
    }
  }
  return violations;
}

List<String> _verifyAndroidApk({
  required File apkFile,
  required _ReleasePolicy policy,
  required _PubspecVersion pubVer,
  required String? sdkDir,
  required String? buildToolsVersion,
}) {
  final String label = _basename(apkFile.path);
  final List<String> violations = <String>[];
  final Uint8List bytes = apkFile.readAsBytesSync();
  final List<_ZipEntryData> entries = _readZipArchive(
    bytes,
    maxTotalUncompressed: policy.maxArchiveUncompressedBytes,
    label: label,
  );
  violations.addAll(
    _scanArchiveEntriesForForbiddenContent(
      containerLabel: label,
      entries: entries,
      policy: policy,
      checkAndroidForbiddenEntries: true,
    ),
  );
  violations.addAll(
    _verifyNoticesEntries(
      containerLabel: label,
      entries: entries,
      policy: policy,
      requireRootDocs: false,
    ),
  );

  // Locate SDK build-tools dynamically (never hardcoded).
  final _AndroidTools tools =
      _locateAndroidTools(sdkDir: sdkDir, buildToolsVersion: buildToolsVersion);

  // aapt2 badging / permissions / xmltree
  if (tools.aapt2 == null) {
    violations.add('$label: aapt2 not found (pass --sdk-dir or set ANDROID_HOME).');
  } else {
    final String permsOut =
        _runChecked(tools.aapt2!, <String>['dump', 'permissions', apkFile.path]);
    final RegExp permLine =
        RegExp(r"uses-permission(?:-sdk-23)?:\s*name='([^']+)'");
    for (final Match m in permLine.allMatches(permsOut)) {
      final String perm = m.group(1)!;
      if (!policy.androidPermissionAllowlist.contains(perm)) {
        violations.add('$label: APK declares disallowed permission "$perm".');
      }
    }

    final String xmlTree = _runChecked(
      tools.aapt2!,
      <String>['dump', 'xmltree', apkFile.path, '--file', 'AndroidManifest.xml'],
    );
    final RegExp falseVal = RegExp(
      r'=(?:\(type\s+0x[0-9a-f]+\))?"?(0x0|false)"?(?:\s|$)',
      caseSensitive: false,
    );
    final RegExp trueVal = RegExp(
      r'=(?:\(type\s+0x[0-9a-f]+\))?"?(0xffffffff|0x1|true)"?(?:\s|$)',
      caseSensitive: false,
    );

    final List<String> allowLines = xmlTree
        .split('\n')
        .where((String l) => l.contains('allowBackup'))
        .toList();
    if (allowLines.isEmpty || allowLines.any((String l) => !falseVal.hasMatch(l))) {
      violations.add('$label: allowBackup=false missing or violated.');
    }
    final List<String> clearLines = xmlTree
        .split('\n')
        .where((String l) => l.contains('usesCleartextTraffic'))
        .toList();
    if (clearLines.isEmpty || clearLines.any((String l) => !falseVal.hasMatch(l))) {
      violations.add('$label: usesCleartextTraffic=false missing or violated.');
    }
    if (xmlTree
        .split('\n')
        .where((String l) => l.contains('debuggable'))
        .any(trueVal.hasMatch)) {
      violations.add('$label: debuggable=true detected in release APK.');
    }
    if (!xmlTree.contains('dataExtractionRules')) {
      violations.add('$label: missing dataExtractionRules attribute.');
    }
    if (!xmlTree.contains('fullBackupContent')) {
      violations.add('$label: missing fullBackupContent attribute.');
    }

    // Verify split-ABI versionCode matches abiBase + pubspecBuildNumber.
    final String badging =
        _runChecked(tools.aapt2!, <String>['dump', 'badging', apkFile.path]);
    final Match? vcMatch = RegExp(r"versionCode='(\d+)'").firstMatch(badging);
    for (final MapEntry<String, int> abi in policy.abiVersionCodeBases.entries) {
      if (label.contains(abi.key)) {
        final int expectedVc = abi.value + pubVer.buildNumber;
        final int? actualVc =
            vcMatch != null ? int.tryParse(vcMatch.group(1)!) : null;
        if (actualVc != expectedVc) {
          violations.add(
            '$label: split-ABI versionCode mismatch (expected $expectedVc, got $actualVc).',
          );
        }
      }
    }
  }

  // apksigner v2 + v3 + pinned cert SHA-256
  if (tools.apksigner == null) {
    violations.add('$label: apksigner not found (pass --sdk-dir or set ANDROID_HOME).');
  } else {
    final String sigOut = _runChecked(
      tools.apksigner!,
      <String>['verify', '--verbose', '--print-certs', apkFile.path],
    );
    if (policy.forbidV1 &&
        RegExp(r'Verified using v1 scheme.*:\s*true', caseSensitive: false)
            .hasMatch(sigOut)) {
      violations.add('$label: v1 JAR signing must be disabled.');
    }
    if (policy.requireV2 &&
        !RegExp(r'Verified using v2 scheme.*:\s*true', caseSensitive: false)
            .hasMatch(sigOut)) {
      violations.add('$label: APK Signature Scheme v2 verification failed.');
    }
    if (policy.requireV3 &&
        !RegExp(r'Verified using v3 scheme.*:\s*true', caseSensitive: false)
            .hasMatch(sigOut)) {
      violations.add('$label: APK Signature Scheme v3 verification failed.');
    }
    if (!sigOut.toLowerCase().contains(policy.pinnedCertSha256)) {
      violations.add(
        '$label: signing certificate SHA-256 does not match pinned fingerprint.',
      );
    }
  }

  // zipalign -c -P 16 4
  if (tools.zipalign == null) {
    violations.add('$label: zipalign not found (pass --sdk-dir or set ANDROID_HOME).');
  } else {
    final int pageKb = policy.requirePageAlignmentBytes ~/ 1024;
    final ProcessResult zaRes = Process.runSync(
      tools.zipalign!,
      <String>['-c', '-P', '$pageKb', '4', apkFile.path],
    );
    if (zaRes.exitCode != 0) {
      violations.add('$label: zipalign -c -P $pageKb 4 failed.');
    }
  }

  return violations;
}

List<String> _verifyAndroidAab({
  required File aabFile,
  required _ReleasePolicy policy,
  required String? bundletoolJar,
}) {
  final String label = _basename(aabFile.path);
  final List<String> violations = <String>[];
  final Uint8List bytes = aabFile.readAsBytesSync();
  final List<_ZipEntryData> entries = _readZipArchive(
    bytes,
    maxTotalUncompressed: policy.maxArchiveUncompressedBytes,
    label: label,
  );
  violations.addAll(
    _scanArchiveEntriesForForbiddenContent(
      containerLabel: label,
      entries: entries,
      policy: policy,
      checkAndroidForbiddenEntries: true,
    ),
  );
  violations.addAll(
    _verifyNoticesEntries(
      containerLabel: label,
      entries: entries,
      policy: policy,
      requireRootDocs: false,
    ),
  );

  final List<String>? btCmd = _findBundletool(bundletoolJar);
  if (btCmd == null) {
    violations.add(
      '$label: bundletool unavailable (fail-closed). Set --bundletool-jar, PIQ_BUNDLETOOL_JAR, or PATH.',
    );
  } else {
    final String manifestXml = _runChecked(
      btCmd.first,
      <String>[
        ...btCmd.skip(1),
        'dump',
        'manifest',
        '--bundle=${aabFile.path}',
      ],
    );
    violations.addAll(
      _verifyAndroidManifestXml(
        manifestXml: manifestXml,
        sourceLabel: label,
        policy: policy,
      ),
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// R10 & R11: Windows Release ZIP / Dir, native_assets.json & PE Inspector
// ---------------------------------------------------------------------------

List<String> _verifyNativeAssetsJson({
  required String rawJson,
  required String label,
  required _ReleasePolicy policy,
}) {
  final List<String> violations = <String>[];
  for (final RegExp pat in policy.windowsForbiddenPathPatterns) {
    if (pat.hasMatch(rawJson)) {
      violations.add(
        '$label: native_assets.json raw content matches forbidden path pattern /${pat.pattern}/.',
      );
    }
  }
  try {
    final Object? decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      violations.add('$label: native_assets.json root must be a JSON object.');
      return violations;
    }
    final List<String> allStrings = <String>[];
    void walk(Object? node) {
      if (node is String) {
        allStrings.add(node);
      } else if (node is List<dynamic>) {
        for (final Object? item in node) {
          walk(item);
        }
      } else if (node is Map<String, dynamic>) {
        for (final Object? v in node.values) {
          walk(v);
        }
      }
    }

    walk(decoded);
    for (final String s in allStrings) {
      for (final RegExp pat in policy.windowsForbiddenPathPatterns) {
        if (pat.hasMatch(s)) {
          violations.add(
            '$label: native_assets.json value "$s" matches forbidden path pattern.',
          );
        }
      }
    }
    final Object? assets = decoded['native-assets'];
    if (assets is Map<String, dynamic>) {
      final Object? winX64 = assets['windows_x64'];
      if (winX64 is Map<String, dynamic>) {
        final Object? sqliteMapping =
            winX64['package:sqlite3/src/ffi/libsqlite3.g.dart'];
        if (sqliteMapping is List<dynamic> && sqliteMapping.length >= 2) {
          final String target = sqliteMapping[1].toString();
          if (target != 'sqlite3mc.dll') {
            violations.add(
              '$label: native_assets.json sqlite3 target must be relative "sqlite3mc.dll" (got "$target").',
            );
          }
        }
      }
    }
  } on FormatException catch (e) {
    violations.add('$label: native_assets.json is invalid JSON (${e.message}).');
  }
  return violations;
}

List<String> _verifyWindowsPeBinary({
  required Uint8List peBytes,
  required String label,
  required _ReleasePolicy policy,
}) {
  final List<String> violations = <String>[];
  if (peBytes.length < 0x40 || peBytes[0] != 0x4D || peBytes[1] != 0x5A) {
    violations.add('$label: missing MZ DOS header.');
    return violations;
  }
  final ByteData bd = ByteData.sublistView(peBytes);
  final int peOffset = bd.getUint32(0x3C, Endian.little);
  if (peOffset + 24 + 72 > peBytes.length) {
    violations.add('$label: PE header offset out of bounds.');
    return violations;
  }
  if (peBytes[peOffset] != 0x50 ||
      peBytes[peOffset + 1] != 0x45 ||
      peBytes[peOffset + 2] != 0x00 ||
      peBytes[peOffset + 3] != 0x00) {
    violations.add('$label: missing PE signature.');
    return violations;
  }
  final int optionalOffset = peOffset + 24;
  final int optMagic = bd.getUint16(optionalOffset, Endian.little);
  if (optMagic != 0x010B && optMagic != 0x020B) {
    violations.add(
      '$label: unsupported PE Optional Header magic 0x${optMagic.toRadixString(16)}.',
    );
    return violations;
  }
  // DllCharacteristics sits at offset 70 (0x46) in both PE32 and PE32+ Optional Headers.
  final int dllChar = bd.getUint16(optionalOffset + 70, Endian.little);
  policy.requiredPeDllCharacteristics.forEach((String flagName, int mask) {
    if ((dllChar & mask) == 0) {
      violations.add(
        '$label: PE DllCharacteristics (0x${dllChar.toRadixString(16)}) missing $flagName (0x${mask.toRadixString(16)}).',
      );
    }
  });

  // Binary ASCII + UTF-16LE forbidden test-macro & path-leak scan.
  final List<String> needles = <String>[
    ...policy.windowsForbiddenBinaryStrings,
    'my_project',
  ];
  for (final String needle in needles) {
    if (_indexOfAsciiCaseInsensitive(peBytes, needle) != -1) {
      violations.add('$label: PE binary contains forbidden ASCII string "$needle".');
    }
    if (_indexOfUtf16LeCaseInsensitive(peBytes, needle) != -1) {
      violations.add(
        '$label: PE binary contains forbidden UTF-16LE string "$needle".',
      );
    }
  }
  return violations;
}

List<String> _verifyWindowsZip({
  required File zipFile,
  required _ReleasePolicy policy,
}) {
  final String label = _basename(zipFile.path);
  final List<String> violations = <String>[];
  final List<_ZipEntryData> entries = _readZipArchive(
    zipFile.readAsBytesSync(),
    maxTotalUncompressed: policy.maxArchiveUncompressedBytes,
    label: label,
  );
  violations.addAll(
    _scanArchiveEntriesForForbiddenContent(
      containerLabel: label,
      entries: entries,
      policy: policy,
      checkAndroidForbiddenEntries: false,
    ),
  );
  violations.addAll(
    _verifyNoticesEntries(
      containerLabel: label,
      entries: entries,
      policy: policy,
      requireRootDocs: true,
    ),
  );

  bool hasExe = false;
  bool hasSqlite3mc = false;
  for (final _ZipEntryData e in entries) {
    if (e.isDirectory) continue;
    final String normLower = e.name.replaceAll('\\', '/').toLowerCase();
    if (normLower == 'native_assets.json') {
      violations.addAll(
        _verifyNativeAssetsJson(
          rawJson: utf8.decode(e.uncompressedBytes, allowMalformed: true),
          label: label,
          policy: policy,
        ),
      );
    } else if (normLower == 'periodiq.exe') {
      hasExe = true;
      violations.addAll(
        _verifyWindowsPeBinary(
          peBytes: e.uncompressedBytes,
          label: '$label!periodiq.exe',
          policy: policy,
        ),
      );
    } else if (normLower == 'sqlite3mc.dll') {
      hasSqlite3mc = true;
    }
  }
  if (!hasExe) {
    violations.add('$label: missing periodiq.exe in Windows ZIP root.');
  }
  if (!hasSqlite3mc) {
    violations.add('$label: missing sqlite3mc.dll in Windows ZIP root.');
  }
  return violations;
}

List<String> _verifyWindowsDir({
  required Directory dir,
  required _ReleasePolicy policy,
}) {
  final String label = _basename(dir.path);
  final List<String> violations = <String>[];
  final List<FileSystemEntity> all =
      dir.listSync(recursive: true, followLinks: false);
  bool hasExe = false;
  bool hasSqlite3mc = false;
  bool hasRootLicense = false;
  bool hasRootNotice = false;
  bool hasRootThirdParty = false;
  bool hasBundledThirdParty = false;
  bool hasNoticesZ = false;
  final String bundledSuffix =
      policy.noticeBundledAssetPath.replaceAll('\\', '/').toLowerCase();

  for (final FileSystemEntity entity in all) {
    final String rel = _relativePath(dir, entity.path);
    final String relLower = rel.toLowerCase();
    if (FileSystemEntity.isLinkSync(entity.path)) {
      violations.add('$label!$rel (symbolic link forbidden in release dir)');
      continue;
    }
    if (entity is! File) continue;

    final String? nameReason = _classifyFileName(rel, policy);
    if (nameReason != null) {
      violations.add('$label!$rel ($nameReason)');
    }
    final Uint8List bytes = entity.readAsBytesSync();
    if (_containsBackupKeyset(bytes)) {
      violations.add('$label!$rel (backup JSON keyset leaked)');
    }
    if (relLower == 'native_assets.json') {
      violations.addAll(
        _verifyNativeAssetsJson(
          rawJson: utf8.decode(bytes, allowMalformed: true),
          label: label,
          policy: policy,
        ),
      );
    } else if (relLower == 'periodiq.exe') {
      hasExe = true;
      violations.addAll(
        _verifyWindowsPeBinary(
          peBytes: bytes,
          label: '$label!periodiq.exe',
          policy: policy,
        ),
      );
    } else if (relLower == 'sqlite3mc.dll') {
      hasSqlite3mc = true;
    } else if (relLower == 'license') {
      hasRootLicense = bytes.isNotEmpty;
    } else if (relLower == 'notice') {
      hasRootNotice = bytes.isNotEmpty;
      if (!utf8.decode(bytes, allowMalformed: true).contains(policy.noticeRootFile)) {
        violations.add('$label!NOTICE must reference ${policy.noticeRootFile}.');
      }
    } else if (relLower == policy.noticeRootFile.toLowerCase()) {
      hasRootThirdParty = true;
      violations.addAll(
        _verifyNoticeTokens(
          '$label!$rel',
          utf8.decode(bytes, allowMalformed: true),
          policy,
        ),
      );
    } else if (relLower.endsWith(bundledSuffix)) {
      hasBundledThirdParty = true;
      violations.addAll(
        _verifyNoticeTokens(
          '$label!$rel',
          utf8.decode(bytes, allowMalformed: true),
          policy,
        ),
      );
    } else if (relLower.endsWith('/notices.z') || relLower == 'notices.z') {
      hasNoticesZ = bytes.isNotEmpty;
    }
  }

  if (!hasExe) violations.add('$label: missing periodiq.exe.');
  if (!hasSqlite3mc) violations.add('$label: missing sqlite3mc.dll.');
  if (!hasRootLicense) violations.add('$label: missing root LICENSE.');
  if (!hasRootNotice) violations.add('$label: missing root NOTICE.');
  if (!hasRootThirdParty) {
    violations.add('$label: missing root ${policy.noticeRootFile}.');
  }
  if (!hasBundledThirdParty) {
    violations.add('$label: missing bundled ${policy.noticeBundledAssetPath}.');
  }
  if (!hasNoticesZ) violations.add('$label: missing or empty NOTICES.Z.');
  return violations;
}

// ---------------------------------------------------------------------------
// R12: SHA256SUMS.txt Generator & Verifier (HEAD + tree SHA traceability)
// ---------------------------------------------------------------------------

void _generateSha256Sums({
  required File outFile,
  required List<File> artifacts,
  required Directory repoRoot,
  required _ReleasePolicy policy,
  required _PubspecVersion pubVer,
  required bool allowDirtyHead,
}) {
  if (!allowDirtyHead) {
    final String dirty = _runChecked(
      'git',
      <String>['-C', repoRoot.path, 'status', '--porcelain'],
    ).trim();
    if (dirty.isNotEmpty) {
      throw const _GateFailure(
        'Working tree is dirty; commit release tag state before generating SHA256SUMS.txt (or pass --allow-dirty-head for self-test).',
      );
    }
  }
  final String headSha =
      _runChecked('git', <String>['-C', repoRoot.path, 'rev-parse', 'HEAD'])
          .trim();
  final String treeSha = _runChecked(
    'git',
    <String>['-C', repoRoot.path, 'rev-parse', 'HEAD^{tree}'],
  ).trim();
  final List<String> abiSummary = policy.abiVersionCodeBases.entries
      .map((MapEntry<String, int> e) => '${e.key}=${e.value + pubVer.buildNumber}')
      .toList()
    ..sort();

  final StringBuffer sb = StringBuffer()
    ..writeln('# PeriodIQ v${pubVer.name}+${pubVer.buildNumber} Release Checksums')
    ..writeln('# HEAD: $headSha')
    ..writeln('# TREE: $treeSha')
    ..writeln('# ANDROID_VERSION_CODES: ${abiSummary.join(' ')}')
    ..writeln('# ANDROID_SIGNING_CERT_SHA256: ${policy.pinnedCertSha256}')
    ..writeln();

  final List<File> sorted = List<File>.from(artifacts)
    ..sort((File a, File b) => _basename(a.path).compareTo(_basename(b.path)));
  for (final File f in sorted) {
    final Uint8List bytes = f.readAsBytesSync();
    final String hex = _toHex(Sha256Pure.digest(bytes));
    sb.writeln('$hex  ${_basename(f.path)}  # bytes=${bytes.length}');
  }
  outFile.parent.createSync(recursive: true);
  outFile.writeAsStringSync(sb.toString());
}

List<String> _verifySha256Sums({
  required File sumsFile,
  required Directory artifactsDir,
  required Directory repoRoot,
  required bool allowHeadMismatch,
}) {
  final List<String> violations = <String>[];
  if (!sumsFile.existsSync()) {
    return <String>['Missing SHA256SUMS.txt: ${sumsFile.path}'];
  }
  final List<String> lines = sumsFile.readAsLinesSync();
  String? recordedHead;
  String? recordedTree;
  int entryCount = 0;

  for (final String rawLine in lines) {
    final String line = rawLine.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('# HEAD:')) {
      recordedHead = line.substring('# HEAD:'.length).trim();
      continue;
    }
    if (line.startsWith('# TREE:')) {
      recordedTree = line.substring('# TREE:'.length).trim();
      continue;
    }
    if (line.startsWith('#')) continue;

    final Match? m = RegExp(
      r'^([0-9a-fA-F]{64})\s+\*?([^\s#]+)(?:\s+#\s*bytes=(\d+))?$',
    ).firstMatch(line);
    if (m == null) {
      violations.add('SHA256SUMS.txt malformed line: "$line"');
      continue;
    }
    entryCount++;
    final String expectedHex = m.group(1)!.toLowerCase();
    final String fileName = m.group(2)!;
    final int? expectedBytes =
        m.group(3) != null ? int.tryParse(m.group(3)!) : null;
    final File target = File(_join(artifactsDir.path, fileName));
    if (!target.existsSync()) {
      violations.add('SHA256SUMS.txt references missing artifact: $fileName');
      continue;
    }
    final Uint8List data = target.readAsBytesSync();
    final String actualHex = _toHex(Sha256Pure.digest(data));
    if (actualHex != expectedHex) {
      violations.add(
        'SHA256SUMS.txt hash mismatch for $fileName (expected $expectedHex, got $actualHex).',
      );
    }
    if (expectedBytes != null && data.length != expectedBytes) {
      violations.add(
        'SHA256SUMS.txt byte-size mismatch for $fileName (expected $expectedBytes, got ${data.length}).',
      );
    }
  }

  if (recordedHead == null || !RegExp(r'^[0-9a-f]{40}$').hasMatch(recordedHead)) {
    violations.add('SHA256SUMS.txt missing valid 40-char # HEAD: SHA.');
  }
  if (recordedTree == null || !RegExp(r'^[0-9a-f]{40}$').hasMatch(recordedTree)) {
    violations.add('SHA256SUMS.txt missing valid 40-char # TREE: SHA.');
  }
  if (entryCount == 0) {
    violations.add('SHA256SUMS.txt contains zero checksum entries.');
  }

  if (!allowHeadMismatch && recordedHead != null && recordedTree != null) {
    final String curHead =
        _runChecked('git', <String>['-C', repoRoot.path, 'rev-parse', 'HEAD'])
            .trim();
    final String curTree = _runChecked(
      'git',
      <String>['-C', repoRoot.path, 'rev-parse', 'HEAD^{tree}'],
    ).trim();
    if (recordedHead != curHead) {
      violations.add(
        'SHA256SUMS.txt HEAD ($recordedHead) != current HEAD ($curHead).',
      );
    }
    if (recordedTree != curTree) {
      violations.add(
        'SHA256SUMS.txt TREE ($recordedTree) != current TREE ($curTree).',
      );
    }
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Built-In Poisoned-Fixture Self-Tests (Gate 4 Anti-Tautology Guarantee)
// ---------------------------------------------------------------------------

Uint8List _buildSyntheticZip(
  List<({String name, Uint8List data, bool isSymlink})> items,
) {
  final BytesBuilder body = BytesBuilder();
  final BytesBuilder cd = BytesBuilder();
  int offset = 0;

  for (final item in items) {
    final Uint8List nameBytes = Uint8List.fromList(utf8.encode(item.name));
    final Uint8List payload = item.isSymlink ? Uint8List(0) : item.data;
    final int crc = _crc32(payload);

    final ByteData lfh = ByteData(30);
    lfh.setUint32(0, 0x04034b50, Endian.little);
    lfh.setUint16(4, 20, Endian.little);
    lfh.setUint16(6, 0, Endian.little);
    lfh.setUint16(8, 0, Endian.little); // STORED
    lfh.setUint32(14, crc, Endian.little);
    lfh.setUint32(18, payload.length, Endian.little);
    lfh.setUint32(22, payload.length, Endian.little);
    lfh.setUint16(26, nameBytes.length, Endian.little);
    lfh.setUint16(28, 0, Endian.little);
    body.add(lfh.buffer.asUint8List());
    body.add(nameBytes);
    body.add(payload);

    final ByteData cdfh = ByteData(46);
    cdfh.setUint32(0, 0x02014b50, Endian.little);
    cdfh.setUint16(4, (3 << 8) | 20, Endian.little); // Unix
    cdfh.setUint16(6, 20, Endian.little);
    cdfh.setUint16(8, 0, Endian.little);
    cdfh.setUint16(10, 0, Endian.little);
    cdfh.setUint32(16, crc, Endian.little);
    cdfh.setUint32(20, payload.length, Endian.little);
    cdfh.setUint32(24, payload.length, Endian.little);
    cdfh.setUint16(28, nameBytes.length, Endian.little);
    cdfh.setUint32(
      38,
      item.isSymlink ? (0xA1FF << 16) : (0x81A4 << 16),
      Endian.little,
    );
    cdfh.setUint32(42, offset, Endian.little);
    cd.add(cdfh.buffer.asUint8List());
    cd.add(nameBytes);

    offset += 30 + nameBytes.length + payload.length;
  }

  final Uint8List cdBytes = cd.toBytes();
  final ByteData eocd = ByteData(22);
  eocd.setUint32(0, 0x06054b50, Endian.little);
  eocd.setUint16(8, items.length, Endian.little);
  eocd.setUint16(10, items.length, Endian.little);
  eocd.setUint32(12, cdBytes.length, Endian.little);
  eocd.setUint32(16, offset, Endian.little);

  final BytesBuilder full = BytesBuilder()
    ..add(body.toBytes())
    ..add(cdBytes)
    ..add(eocd.buffer.asUint8List());
  return full.toBytes();
}

Uint8List _buildSyntheticPe({
  required int dllCharacteristics,
  List<int>? trailingBytes,
}) {
  const int peOffset = 0x80;
  final int totalLen = peOffset + 24 + 96 + (trailingBytes?.length ?? 0);
  final Uint8List buf = Uint8List(totalLen);
  final ByteData bd = ByteData.sublistView(buf);
  buf[0] = 0x4D; // 'M'
  buf[1] = 0x5A; // 'Z'
  bd.setUint32(0x3C, peOffset, Endian.little);
  buf[peOffset] = 0x50; // 'P'
  buf[peOffset + 1] = 0x45; // 'E'
  bd.setUint16(peOffset + 24, 0x020B, Endian.little); // PE32+
  bd.setUint16(peOffset + 24 + 70, dllCharacteristics, Endian.little);
  if (trailingBytes != null && trailingBytes.isNotEmpty) {
    buf.setRange(peOffset + 24 + 96, totalLen, trailingBytes);
  }
  return buf;
}

Uint8List _encodeUtf16Le(String text) {
  final Uint8List out = Uint8List(text.length * 2);
  for (int i = 0; i < text.length; i++) {
    final int code = text.codeUnitAt(i);
    out[i * 2] = code & 0xFF;
    out[i * 2 + 1] = (code >> 8) & 0xFF;
  }
  return out;
}

int _crc32(Uint8List data) {
  int crc = 0xFFFFFFFF;
  for (final int b in data) {
    crc ^= b;
    for (int k = 0; k < 8; k++) {
      crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xEDB88320 : (crc >>> 1);
    }
  }
  return (~crc) & 0xFFFFFFFF;
}

void _runSelfTests(Directory repoRoot, _ReleasePolicy policy) {
  final Directory tmp =
      Directory.systemTemp.createTempSync('piq_gate4_selftest_');
  int passed = 0;

  void assertTrue(String name, bool cond, [String detail = '']) {
    if (!cond) {
      throw _GateFailure('Self-test FAILED [$name]: $detail');
    }
    passed++;
    stdout.writeln('  [PASS] $name');
  }

  try {
    final _PubspecVersion pubVer = _readPubspecVersion(repoRoot);
    final String cleanNotices = policy.noticeMandatoryTokens.join('\n');
    const String cleanManifest = '''
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
  <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
  <uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED" />
  <uses-permission android:name="android.permission.CAMERA" />
  <application
      android:allowBackup="false"
      android:usesCleartextTraffic="false"
      android:dataExtractionRules="@xml/data_extraction_rules"
      android:fullBackupContent="@xml/full_backup_content">
    <provider android:name=".ExportShareProvider" android:exported="false" />
    <receiver android:name=".ReminderReceiver" android:exported="false" />
  </application>
</manifest>
''';
    const String cleanD2d = '''
<data-extraction-rules>
  <cloud-backup>
    <exclude domain="root" path="." />
    <exclude domain="database" path="." />
    <exclude domain="sharedpref" path="." />
    <exclude domain="file" path="." />
    <exclude domain="external" path="." />
    <exclude domain="device_file" path="." />
    <exclude domain="device_database" path="." />
  </cloud-backup>
  <device-transfer>
    <exclude domain="root" path="." />
    <exclude domain="database" path="." />
    <exclude domain="sharedpref" path="." />
    <exclude domain="file" path="." />
    <exclude domain="external" path="." />
    <exclude domain="device_file" path="." />
    <exclude domain="device_database" path="." />
  </device-transfer>
</data-extraction-rules>
''';

    // 1. Clean manifest + D2D XML
    assertTrue(
      'clean-android-manifest',
      _verifyAndroidManifestXml(
        manifestXml: cleanManifest,
        sourceLabel: 'clean.xml',
        policy: policy,
      ).isEmpty,
    );
    assertTrue(
      'clean-d2d-xml',
      _verifyBackupXml(
        xml: cleanD2d,
        label: 'clean_d2d.xml',
        requiredSections: const <String>['cloud-backup', 'device-transfer'],
        requiredDomains: policy.androidExcludedBackupDomains,
      ).isEmpty,
    );

    // 2. Poisoned ACCESS_NETWORK_STATE manifest
    final List<String> netStateHits = _verifyAndroidManifestXml(
      manifestXml: cleanManifest.replaceFirst(
        'android.permission.CAMERA',
        'android.permission.ACCESS_NETWORK_STATE',
      ),
      sourceLabel: 'poison_net.xml',
      policy: policy,
    );
    assertTrue(
      'reject-access-network-state-manifest',
      netStateHits.any((String s) => s.contains('ACCESS_NETWORK_STATE')),
    );

    // 3. Poisoned INTERNET + allowBackup=true + missing cleartext + exported=true
    final List<String> multiBadManifest = _verifyAndroidManifestXml(
      manifestXml: '''
<manifest>
  <uses-permission android:name="android.permission.INTERNET" />
  <application android:allowBackup="true" android:debuggable="true">
    <provider android:name=".ExportShareProvider" android:exported="true" />
  </application>
</manifest>
''',
      sourceLabel: 'poison_multi.xml',
      policy: policy,
    );
    assertTrue(
      'reject-internet-allowbackup-debuggable-exported',
      multiBadManifest.any((String s) => s.contains('INTERNET')) &&
          multiBadManifest.any((String s) => s.contains('allowBackup')) &&
          multiBadManifest.any((String s) => s.contains('debuggable')) &&
          multiBadManifest.any((String s) => s.contains('usesCleartextTraffic')) &&
          multiBadManifest.any((String s) => s.contains('ExportShareProvider')),
    );

    // 4. Poisoned D2D XML with <include> and missing domain
    final List<String> badD2d = _verifyBackupXml(
      xml: '<data-extraction-rules><cloud-backup><include domain="file"/></cloud-backup></data-extraction-rules>',
      label: 'poison_d2d.xml',
      requiredSections: const <String>['cloud-backup', 'device-transfer'],
      requiredDomains: policy.androidExcludedBackupDomains,
    );
    assertTrue(
      'reject-poison-d2d-xml',
      badD2d.any((String s) => s.contains('<include>')) &&
          badD2d.any((String s) => s.contains('device-transfer')),
    );

    // 5. Clean Windows Release ZIP
    final String cleanNativeAssets = jsonEncode(<String, dynamic>{
      'format-version': <int>[1, 0, 0],
      'native-assets': <String, dynamic>{
        'windows_x64': <String, dynamic>{
          'package:sqlite3/src/ffi/libsqlite3.g.dart': <String>[
            'absolute',
            'sqlite3mc.dll',
          ],
        },
      },
    });
    final Uint8List goodPe = _buildSyntheticPe(dllCharacteristics: 0x4160);
    final Uint8List cleanWinZipBytes = _buildSyntheticZip(
      <({String name, Uint8List data, bool isSymlink})>[
        (name: 'periodiq.exe', data: goodPe, isSymlink: false),
        (name: 'sqlite3mc.dll', data: Uint8List.fromList(<int>[77, 90]), isSymlink: false),
        (name: 'native_assets.json', data: Uint8List.fromList(utf8.encode(cleanNativeAssets)), isSymlink: false),
        (name: 'LICENSE', data: Uint8List.fromList(utf8.encode('PolyForm Noncommercial License 1.0.0')), isSymlink: false),
        (name: 'NOTICE', data: Uint8List.fromList(utf8.encode('See THIRD_PARTY_NOTICES.txt')), isSymlink: false),
        (name: 'THIRD_PARTY_NOTICES.txt', data: Uint8List.fromList(utf8.encode(cleanNotices)), isSymlink: false),
        (name: 'data/flutter_assets/assets/notices/THIRD_PARTY_NOTICES.txt', data: Uint8List.fromList(utf8.encode(cleanNotices)), isSymlink: false),
        (name: 'data/flutter_assets/NOTICES.Z', data: Uint8List.fromList(<int>[0x1F, 0x8B, 0x08]), isSymlink: false),
      ],
    );
    final File cleanWinZipFile = File(_join(tmp.path, 'clean-win.zip'))
      ..writeAsBytesSync(cleanWinZipBytes);
    final List<String> cleanWinHits =
        _verifyWindowsZip(zipFile: cleanWinZipFile, policy: policy);
    assertTrue('clean-windows-zip', cleanWinHits.isEmpty, cleanWinHits.join('; '));

    // 6. Poisoned native_assets.json with build-machine absolute path
    const String poisonedAbsPath =
        'D:${r'\'}my_pro${'ject'}${r'\'}PeriodIQ${r'\'}coding${r'\'}build${r'\'}sqlite3mc.dll';
    final String badNativeAssets = jsonEncode(<String, dynamic>{
      'format-version': <int>[1, 0, 0],
      'native-assets': <String, dynamic>{
        'windows_x64': <String, dynamic>{
          'package:sqlite3/src/ffi/libsqlite3.g.dart': <String>[
            'absolute',
            poisonedAbsPath,
          ],
        },
      },
    });
    assertTrue(
      'reject-absolute-path-in-native-assets',
      _verifyNativeAssetsJson(
        rawJson: badNativeAssets,
        label: 'poison_assets.json',
        policy: policy,
      ).isNotEmpty,
    );

    // 7. Poisoned THIRD_PARTY_NOTICES.txt missing sqlite3mc
    final String missingSqliteNotice =
        cleanNotices.replaceAll('sqlite3mc', 'omitted_engine');
    assertTrue(
      'reject-missing-sqlite3mc-notice',
      _verifyNoticeTokens('poison_notice.txt', missingSqliteNotice, policy)
          .any((String s) => s.contains('sqlite3mc')),
    );

    // 8. Poisoned PE missing CFG (0x8160 instead of 0x4160)
    assertTrue(
      'reject-pe-missing-cfg',
      _verifyWindowsPeBinary(
        peBytes: _buildSyntheticPe(dllCharacteristics: 0x8160),
        label: 'no_cfg.exe',
        policy: policy,
      ).any((String s) => s.contains('guardCf')),
    );

    // 9. Poisoned PE containing ASCII PERIODIQ_TEST_ISOLATION
    assertTrue(
      'reject-pe-ascii-test-isolation',
      _verifyWindowsPeBinary(
        peBytes: _buildSyntheticPe(
          dllCharacteristics: 0x4160,
          trailingBytes: utf8.encode('xx_PERIODIQ_TEST_ISOLATION_xx'),
        ),
        label: 'poison_iso.exe',
        policy: policy,
      ).any((String s) => s.contains('PERIODIQ_TEST_ISOLATION')),
    );

    // 10. Poisoned PE containing UTF-16LE MENSTRUAL_DB_PATH
    assertTrue(
      'reject-pe-utf16-menstrual-db-path',
      _verifyWindowsPeBinary(
        peBytes: _buildSyntheticPe(
          dllCharacteristics: 0x4160,
          trailingBytes: _encodeUtf16Le('MENSTRUAL_DB_PATH'),
        ),
        label: 'poison_db_env.exe',
        policy: policy,
      ).any((String s) => s.contains('MENSTRUAL_DB_PATH')),
    );

    // 11. Poisoned PE containing PIQ_TEST_SANDBOX_ROOT & build-host path
    const String poisonHost = 'D:${r'\'}my_pro${'ject'}${r'\'}PeriodIQ';
    assertTrue(
      'reject-pe-sandbox-root-and-host-path',
      _verifyWindowsPeBinary(
            peBytes: _buildSyntheticPe(
              dllCharacteristics: 0x4160,
              trailingBytes: utf8.encode('PIQ_TEST_SANDBOX_ROOT|$poisonHost'),
            ),
            label: 'poison_sb.exe',
            policy: policy,
          ).length >=
          2,
    );

    // 12. Poisoned archive entries (.pdb, OFL.txt, DebugProbesKt.bin, VCS proto, .db, backup JSON, symlink)
    final Uint8List poisonZipBytes = _buildSyntheticZip(
      <({String name, Uint8List data, bool isSymlink})>[
        (name: 'DebugProbesKt.bin', data: Uint8List.fromList(<int>[1, 2]), isSymlink: false),
        (name: 'META-INF/version-control-info.textproto', data: Uint8List.fromList(<int>[1]), isSymlink: false),
        (name: 'assets/OFL.txt', data: Uint8List.fromList(utf8.encode('OFL')), isSymlink: false),
        (name: 'periodiq.pdb', data: Uint8List.fromList(<int>[1]), isSymlink: false),
        (name: 'data/app.db', data: Uint8List.fromList(<int>[1]), isSymlink: false),
        (name: 'leak.json', data: Uint8List.fromList(utf8.encode('{"cycles":[],"predictions":[],"exported_at":"x"}')), isSymlink: false),
        (name: 'sym_link', data: Uint8List(0), isSymlink: true),
      ],
    );
    final List<String> poisonZipHits = _scanArchiveEntriesForForbiddenContent(
      containerLabel: 'poison.apk',
      entries: _readZipArchive(
        poisonZipBytes,
        maxTotalUncompressed: policy.maxArchiveUncompressedBytes,
        label: 'poison.apk',
      ),
      policy: policy,
      checkAndroidForbiddenEntries: true,
    );
    assertTrue(
      'reject-poison-archive-entries-and-symlink',
      poisonZipHits.any((String s) => s.contains('DebugProbesKt.bin')) &&
          poisonZipHits.any((String s) => s.contains('version-control-info.textproto')) &&
          poisonZipHits.any((String s) => s.contains('OFL.txt')) &&
          poisonZipHits.any((String s) => s.contains('.pdb')) &&
          poisonZipHits.any((String s) => s.contains('app.db')) &&
          poisonZipHits.any((String s) => s.contains('backup JSON keyset')) &&
          poisonZipHits.any((String s) => s.contains('symbolic link')),
      poisonZipHits.join('; '),
    );

    // 13. SHA256SUMS roundtrip & tamper detection
    final File sumsFile = File(_join(tmp.path, 'SHA256SUMS.txt'));
    _generateSha256Sums(
      outFile: sumsFile,
      artifacts: <File>[cleanWinZipFile],
      repoRoot: repoRoot,
      policy: policy,
      pubVer: pubVer,
      allowDirtyHead: true,
    );
    assertTrue(
      'sha256sums-roundtrip-pass',
      _verifySha256Sums(
        sumsFile: sumsFile,
        artifactsDir: tmp,
        repoRoot: repoRoot,
        allowHeadMismatch: true,
      ).isEmpty,
    );
    final Uint8List tampered = cleanWinZipFile.readAsBytesSync();
    tampered[0] ^= 0x01;
    cleanWinZipFile.writeAsBytesSync(tampered);
    assertTrue(
      'sha256sums-detects-1bit-tamper',
      _verifySha256Sums(
        sumsFile: sumsFile,
        artifactsDir: tmp,
        repoRoot: repoRoot,
        allowHeadMismatch: true,
      ).any((String s) => s.contains('hash mismatch')),
    );

    stdout.writeln(
      '[Gate 4B --self-test] ALL $passed/$passed poisoned & clean fixture checks PASSED.',
    );
  } finally {
    if (tmp.existsSync()) {
      tmp.deleteSync(recursive: true);
    }
  }
}

// ---------------------------------------------------------------------------
// Environment Tool Discovery & Helpers
// ---------------------------------------------------------------------------

final class _AndroidTools {
  const _AndroidTools({
    required this.aapt2,
    required this.apksigner,
    required this.zipalign,
  });

  final String? aapt2;
  final String? apksigner;
  final String? zipalign;
}

_AndroidTools _locateAndroidTools({
  required String? sdkDir,
  required String? buildToolsVersion,
}) {
  final String? resolvedSdk = sdkDir ??
      Platform.environment['ANDROID_HOME'] ??
      Platform.environment['ANDROID_SDK_ROOT'];
  String? pick(String base) {
    final List<String> names = Platform.isWindows
        ? <String>['$base.exe', '$base.bat', base]
        : <String>[base];
    if (resolvedSdk != null && resolvedSdk.isNotEmpty) {
      final Directory btRoot = Directory(_join(resolvedSdk, 'build-tools'));
      if (btRoot.existsSync()) {
        final List<Directory> versions = <Directory>[
          if (buildToolsVersion != null && buildToolsVersion.isNotEmpty)
            Directory(_join(btRoot.path, buildToolsVersion))
          else
            ...btRoot.listSync().whereType<Directory>().toList()
              ..sort((Directory a, Directory b) => b.path.compareTo(a.path)),
        ];
        for (final Directory vDir in versions) {
          for (final String n in names) {
            final File f = File(_join(vDir.path, n));
            if (f.existsSync()) return f.path;
          }
        }
      }
    }
    final String pathEnv = Platform.environment['PATH'] ?? '';
    final String sep = Platform.isWindows ? ';' : ':';
    for (final String dir in pathEnv.split(sep)) {
      if (dir.trim().isEmpty) continue;
      for (final String n in names) {
        final File f = File(_join(dir, n));
        if (f.existsSync()) return f.path;
      }
    }
    return null;
  }

  return _AndroidTools(
    aapt2: pick('aapt2'),
    apksigner: pick('apksigner'),
    zipalign: pick('zipalign'),
  );
}

List<String>? _findBundletool(String? explicitJar) {
  final String? jarPath = (explicitJar != null && explicitJar.isNotEmpty)
      ? explicitJar
      : Platform.environment['PIQ_BUNDLETOOL_JAR'];
  if (jarPath != null && jarPath.isNotEmpty) {
    final File jar = File(jarPath);
    if (jar.existsSync()) {
      return <String>['java', '-jar', jar.path];
    }
    return null;
  }
  final String pathEnv = Platform.environment['PATH'] ?? '';
  final String sep = Platform.isWindows ? ';' : ':';
  final List<String> names = Platform.isWindows
      ? <String>['bundletool.bat', 'bundletool.exe', 'bundletool']
      : <String>['bundletool'];
  for (final String dir in pathEnv.split(sep)) {
    if (dir.trim().isEmpty) continue;
    for (final String n in names) {
      final File f = File(_join(dir, n));
      if (f.existsSync()) return <String>[f.path];
    }
  }
  return null;
}

String _runChecked(String exe, List<String> args) {
  final ProcessResult res = Process.runSync(exe, args);
  if (res.exitCode != 0) {
    throw _GateFailure(
      'Command failed (${res.exitCode}): $exe ${args.join(' ')}\n${res.stdout}\n${res.stderr}',
    );
  }
  return res.stdout.toString();
}

Directory _resolveRepoRoot(String? explicit) {
  if (explicit != null && explicit.isNotEmpty) {
    return Directory(explicit).absolute;
  }
  final File scriptFile = File.fromUri(Platform.script).absolute;
  return scriptFile.parent.parent.parent;
}

_PubspecVersion _readPubspecVersion(Directory repoRoot) {
  final File pubspec = File(_join(repoRoot.path, 'pubspec.yaml'));
  if (!pubspec.existsSync()) {
    throw _GateFailure('Missing pubspec.yaml at ${pubspec.path}');
  }
  final Match? m = RegExp(r'^version:\s*([^\s#+]+)\+(\d+)', multiLine: true)
      .firstMatch(pubspec.readAsStringSync());
  if (m == null) {
    throw const _GateFailure('Unable to parse version: x.y.z+build from pubspec.yaml.');
  }
  return _PubspecVersion(
    name: m.group(1)!,
    buildNumber: int.parse(m.group(2)!),
  );
}

String _toHex(Uint8List bytes) {
  final StringBuffer sb = StringBuffer();
  for (final int b in bytes) {
    sb.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

String _join(String base, String child) {
  final String b = base.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
  final String c = child.replaceAll('\\', '/').replaceAll(RegExp(r'^/+'), '');
  return '$b/$c';
}

String _basename(String path) {
  final String norm = path.replaceAll('\\', '/');
  final int idx = norm.lastIndexOf('/');
  return idx == -1 ? norm : norm.substring(idx + 1);
}

String _relativePath(Directory root, String fullPath) {
  final String r =
      root.path.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
  final String f = fullPath.replaceAll('\\', '/');
  return f.startsWith('$r/') ? f.substring(r.length + 1) : f;
}
