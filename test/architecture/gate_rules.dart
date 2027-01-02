// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';

/// Progressive activation toggles for Gate 1 static rules.
///
/// Module 1 activates all core architectural, supply-chain, header, version,
/// web API, and notice invariants immediately so PR CI stays 100% green today.
/// Modules M2..M8 flip their corresponding flag to `true` in the same change
/// that lands the fix. Every rule function below — active or progressive — is
/// directly exercised with poisoned negative fixtures in `gate_self_test.dart`.
const Map<String, bool> kModuleGateFlags = <String, bool>{
  // Active in Module 1
  'dependencyAllowlist': true,
  'conditionalImports': true,
  'polyformHeaders': true,
  'noLiteralVersionInLibAndWeb': true,
  'webForbiddenApis': true,
  'noticeBundleIntegrity': true,
  'noHardcodedAbsolutePathsInToolCi': true,

  // Progressive activation for M2..M8
  'm2NoFakeCalibratedTelemetry': true,
  'm5StrictCspAndNoInlineScript': true,
  'm5OneShotBridgeTokenDelete': true,
  'm5NoLiteralVersionInTests': true,
  'm6DesktopCjkWeightClamp': true,
  'm6CssNoEnglishContentLiterals': true,
  'm7AndroidD2dXmlAndCleartext': true,
  'm7AndroidScreenPrivacyHooks': true,
  'm7NoExternalSecureStoreDeleteAll': true,
  'm7PpgPrivacyDocSync': true,
};

/// Single-source policy loaded from `tool/ci/privacy_gate_policy.json`.
final class GatePolicy {
  const GatePolicy({
    required this.raw,
    required this.directMainAllowlist,
    required this.directDevAllowlist,
    required this.domainExternalAllowlist,
    required this.transitiveLockAllowlist,
    required this.blockedNameSubstrings,
    required this.blockedNamePrefixes,
    required this.forbiddenApiPatterns,
    required this.allowedRemoteUrlExceptions,
    required this.forbiddenCspDirectives,
    required this.requiredCspTokens,
    required this.forbiddenDomainTerms,
    required this.forbiddenServerSymbols,
    required this.polyformMarker,
    required this.polyformScanTopLines,
    required this.polyformExcludedSubstrings,
    required this.noticeRootFile,
    required this.noticeBundledAssetPath,
    required this.noticeForbiddenRuntimeName,
    required this.noticeMandatoryTokens,
    required this.androidApplicationId,
    required this.androidPermissionAllowlist,
    required this.androidRequiredAppAttributes,
    required this.androidRequiredNonExportedComponents,
    required this.androidRequiredOptionalCameraFeatures,
    required this.androidRequiredExcludedBackupDomains,
    required this.androidRequiredScreenPrivacyTokens,
    required this.forbiddenFileExactNames,
    required this.forbiddenFileExtensions,
  });

  final Map<String, dynamic> raw;
  final Set<String> directMainAllowlist;
  final Set<String> directDevAllowlist;
  final Set<String> domainExternalAllowlist;
  final Set<String> transitiveLockAllowlist;
  final List<String> blockedNameSubstrings;
  final List<String> blockedNamePrefixes;
  final List<RegExp> forbiddenApiPatterns;
  final List<String> allowedRemoteUrlExceptions;
  final List<String> forbiddenCspDirectives;
  final List<String> requiredCspTokens;
  final List<String> forbiddenDomainTerms;
  final List<String> forbiddenServerSymbols;
  final String polyformMarker;
  final int polyformScanTopLines;
  final List<String> polyformExcludedSubstrings;
  final String noticeRootFile;
  final String noticeBundledAssetPath;
  final String noticeForbiddenRuntimeName;
  final List<String> noticeMandatoryTokens;
  final String androidApplicationId;
  final Set<String> androidPermissionAllowlist;
  final Map<String, String> androidRequiredAppAttributes;
  final List<String> androidRequiredNonExportedComponents;
  final List<String> androidRequiredOptionalCameraFeatures;
  final Set<String> androidRequiredExcludedBackupDomains;
  final List<String> androidRequiredScreenPrivacyTokens;
  final Set<String> forbiddenFileExactNames;
  final Set<String> forbiddenFileExtensions;

  factory GatePolicy.loadFromRepoRoot(Directory repoRoot) {
    final File file = File(joinPath(repoRoot.path, 'tool/ci/privacy_gate_policy.json'));
    if (!file.existsSync()) {
      throw StateError('Missing policy manifest: tool/ci/privacy_gate_policy.json');
    }
    return GatePolicy.fromJsonString(file.readAsStringSync());
  }

  factory GatePolicy.fromJsonString(String jsonStr) {
    final Map<String, dynamic> map =
        jsonDecode(jsonStr) as Map<String, dynamic>;
    final Map<String, dynamic> packages =
        map['packages'] as Map<String, dynamic>;
    final Map<String, dynamic> web =
        map['webForbidden'] as Map<String, dynamic>;
    final Map<String, dynamic> polyform =
        map['polyform'] as Map<String, dynamic>;
    final Map<String, dynamic> notices =
        map['notices'] as Map<String, dynamic>;
    final Map<String, dynamic> android =
        map['android'] as Map<String, dynamic>;
    final Map<String, dynamic> forbiddenFiles =
        map['forbiddenFiles'] as Map<String, dynamic>;

    List<String> strList(Object? v) =>
        (v as List<dynamic>).map((dynamic e) => e as String).toList();
    Set<String> strSet(Object? v) => strList(v).toSet();

    final String appId = android['applicationId'] as String;
    final Set<String> perms = strList(android['permissionAllowlist'])
        .map((String p) => p.replaceAll(r'${applicationId}', appId))
        .toSet();
    final Map<String, String> appAttrs =
        (android['requiredApplicationAttributes'] as Map<String, dynamic>)
            .map((String k, dynamic v) => MapEntry<String, String>(k, v as String));

    return GatePolicy(
      raw: map,
      directMainAllowlist: strSet(packages['directMainAllowlist']),
      directDevAllowlist: strSet(packages['directDevAllowlist']),
      domainExternalAllowlist: strSet(packages['domainExternalAllowlist']),
      transitiveLockAllowlist: strSet(packages['transitiveLockAllowlist']),
      blockedNameSubstrings: strList(packages['blockedNameSubstrings']),
      blockedNamePrefixes: strList(packages['blockedNamePrefixes']),
      forbiddenApiPatterns: strList(web['forbiddenApiPatterns'])
          .map((String p) => RegExp(p, caseSensitive: false))
          .toList(),
      allowedRemoteUrlExceptions: strList(web['allowedRemoteUrlExceptions']),
      forbiddenCspDirectives: strList(web['forbiddenCspDirectives']),
      requiredCspTokens: strList(web['requiredCspTokens']),
      forbiddenDomainTerms: strList(web['forbiddenDomainTerms']),
      forbiddenServerSymbols: strList(web['forbiddenServerSymbols']),
      polyformMarker: polyform['requiredMarker'] as String,
      polyformScanTopLines: polyform['scanTopLines'] as int,
      polyformExcludedSubstrings: strList(polyform['excludedPathSubstrings']),
      noticeRootFile: notices['rootFile'] as String,
      noticeBundledAssetPath: notices['bundledAssetPath'] as String,
      noticeForbiddenRuntimeName: notices['forbiddenRuntimeName'] as String,
      noticeMandatoryTokens: strList(notices['mandatoryTokens']),
      androidApplicationId: appId,
      androidPermissionAllowlist: perms,
      androidRequiredAppAttributes: appAttrs,
      androidRequiredNonExportedComponents:
          strList(android['requiredNonExportedComponents']),
      androidRequiredOptionalCameraFeatures:
          android['requiredOptionalCameraFeatures'] != null
              ? strList(android['requiredOptionalCameraFeatures'])
              : const <String>[
                  'android.hardware.camera',
                  'android.hardware.camera.flash',
                ],
      androidRequiredExcludedBackupDomains:
          strSet(android['requiredExcludedBackupDomains']),
      androidRequiredScreenPrivacyTokens:
          strList(android['requiredScreenPrivacyTokens']),
      forbiddenFileExactNames: strSet(forbiddenFiles['exactNamesLowercase']),
      forbiddenFileExtensions: strSet(forbiddenFiles['extensionsLowercase']),
    );
  }

  Set<String> get allAllowedLockPackages => <String>{
        ...directMainAllowlist,
        ...directDevAllowlist,
        ...transitiveLockAllowlist,
      };
}

/// Parses `version:` from `pubspec.yaml` and returns the version name without `+build`.
String parsePubspecVersionName(String content) {
  final Match? match = RegExp(r'^version:\s*([^\s#]+)', multiLine: true)
      .firstMatch(content);
  if (match == null) return '';
  return match.group(1)!.trim().split('+').first.trim();
}

/// Parses direct dependencies and dev_dependencies from `pubspec.yaml`.
({Set<String> main, Set<String> dev}) parsePubspecDirectDependencies(
  String content,
) {
  final Set<String> mainDeps = <String>{};
  final Set<String> devDeps = <String>{};
  String section = '';
  for (final String rawLine in content.split('\n')) {
    final String line = rawLine.replaceAll('\r', '');
    if (line.trim().isEmpty || line.trimLeft().startsWith('#')) continue;
    if (!line.startsWith(' ')) {
      final String key = line.split(':').first.trim();
      section = (key == 'dependencies' || key == 'dev_dependencies') ? key : '';
      continue;
    }
    if (section.isNotEmpty && RegExp(r'^  [a-zA-Z0-9_]+:').hasMatch(line)) {
      final String pkg = line.trim().split(':').first.trim();
      if (section == 'dependencies') {
        mainDeps.add(pkg);
      } else {
        devDeps.add(pkg);
      }
    }
  }
  return (main: mainDeps, dev: devDeps);
}

/// Parses all locked package names from `pubspec.lock`.
Set<String> parsePubspecLockPackages(String content) {
  final Set<String> packages = <String>{};
  bool inPackages = false;
  for (final String rawLine in content.split('\n')) {
    final String line = rawLine.replaceAll('\r', '');
    if (line.trim().isEmpty || line.trimLeft().startsWith('#')) continue;
    if (!line.startsWith(' ')) {
      inPackages = line.trim() == 'packages:';
      continue;
    }
    if (inPackages && RegExp(r'^  [a-zA-Z0-9_]+:$').hasMatch(line)) {
      packages.add(line.trim().replaceAll(':', ''));
    }
  }
  return packages;
}

/// Rule: Exact allowlist validation for `pubspec.yaml` and `pubspec.lock`.
List<String> checkDependencyAllowlist({
  required String pubspecYaml,
  required String pubspecLock,
  required GatePolicy policy,
}) {
  final List<String> violations = <String>[];
  final ({Set<String> main, Set<String> dev}) direct =
      parsePubspecDirectDependencies(pubspecYaml);
  final Set<String> locked = parsePubspecLockPackages(pubspecLock);

  if (direct.main.isEmpty) {
    violations.add('pubspec.yaml parsed zero direct dependencies.');
  }
  if (locked.isEmpty) {
    violations.add('pubspec.lock parsed zero locked packages.');
  }

  for (final String pkg in direct.main) {
    if (!policy.directMainAllowlist.contains(pkg)) {
      violations.add('pubspec.yaml direct dependency not in allowlist: $pkg');
    }
    if (_matchesBlockedPackageHeuristic(pkg, policy)) {
      violations.add('pubspec.yaml direct dependency matches blocked telemetry/network rule: $pkg');
    }
  }
  for (final String pkg in direct.dev) {
    if (!policy.directDevAllowlist.contains(pkg)) {
      violations.add('pubspec.yaml dev dependency not in allowlist: $pkg');
    }
    if (_matchesBlockedPackageHeuristic(pkg, policy)) {
      violations.add('pubspec.yaml dev dependency matches blocked telemetry/network rule: $pkg');
    }
  }

  final Set<String> allowedLock = policy.allAllowedLockPackages;
  for (final String pkg in locked) {
    if (!allowedLock.contains(pkg)) {
      violations.add('pubspec.lock package not in allowlist: $pkg');
    }
    if (_matchesBlockedPackageHeuristic(pkg, policy)) {
      violations.add('pubspec.lock package matches blocked telemetry/network rule: $pkg');
    }
  }
  return violations;
}

bool _matchesBlockedPackageHeuristic(String pkg, GatePolicy policy) {
  final String lower = pkg.toLowerCase();
  for (final String prefix in policy.blockedNamePrefixes) {
    if (lower.startsWith(prefix.toLowerCase())) return true;
  }
  for (final String sub in policy.blockedNameSubstrings) {
    if (lower.contains(sub.toLowerCase())) return true;
  }
  return false;
}

/// Strips Dart `//`, `///`, and nested `/* ... */` comments while preserving string literals.
String stripDartComments(String source) {
  final StringBuffer out = StringBuffer();
  int i = 0;
  final int n = source.length;
  while (i < n) {
    final String ch = source[i];
    final String next = i + 1 < n ? source[i + 1] : '';

    // Raw strings: r'...', r"...", r'''...''', r"""..."""
    if ((ch == 'r' || ch == 'R') && (next == "'" || next == '"')) {
      final int quoteStart = i + 1;
      final String q = source[quoteStart];
      final bool isTriple =
          quoteStart + 2 < n && source[quoteStart + 1] == q && source[quoteStart + 2] == q;
      final String delim = isTriple ? '$q$q$q' : q;
      out.write(ch);
      out.write(delim);
      i = quoteStart + delim.length;
      final int endIdx = source.indexOf(delim, i);
      if (endIdx == -1) {
        out.write(source.substring(i));
        break;
      }
      out.write(source.substring(i, endIdx + delim.length));
      i = endIdx + delim.length;
      continue;
    }

    // Standard strings: '...', "...", '''...''', """..."""
    if (ch == "'" || ch == '"') {
      final bool isTriple = i + 2 < n && source[i + 1] == ch && source[i + 2] == ch;
      final String delim = isTriple ? '$ch$ch$ch' : ch;
      out.write(delim);
      i += delim.length;
      while (i < n) {
        if (source[i] == r'\' && i + 1 < n) {
          out.write(source[i]);
          out.write(source[i + 1]);
          i += 2;
          continue;
        }
        if (isTriple) {
          if (i + 2 < n &&
              source[i] == ch &&
              source[i + 1] == ch &&
              source[i + 2] == ch) {
            out.write(delim);
            i += 3;
            break;
          }
        } else if (source[i] == ch) {
          out.write(ch);
          i++;
          break;
        }
        out.write(source[i]);
        i++;
      }
      continue;
    }

    // Line comment
    if (ch == '/' && next == '/') {
      i += 2;
      while (i < n && source[i] != '\n') {
        i++;
      }
      continue;
    }

    // Nested block comment (Dart supports nested /* /* */ */)
    if (ch == '/' && next == '*') {
      int depth = 1;
      i += 2;
      while (i < n && depth > 0) {
        if (i + 1 < n && source[i] == '/' && source[i + 1] == '*') {
          depth++;
          i += 2;
        } else if (i + 1 < n && source[i] == '*' && source[i + 1] == '/') {
          depth--;
          i += 2;
        } else {
          i++;
        }
      }
      out.write(' ');
      continue;
    }

    out.write(ch);
    i++;
  }
  return out.toString();
}

/// Strips JS/CSS `//` (JS only) and `/* ... */` comments while preserving string literals.
String stripJsOrCssComments(String source, {required bool allowLineComments}) {
  final StringBuffer out = StringBuffer();
  int i = 0;
  final int n = source.length;
  while (i < n) {
    final String ch = source[i];
    final String next = i + 1 < n ? source[i + 1] : '';

    if (ch == "'" || ch == '"' || ch == '`') {
      final String quote = ch;
      out.write(ch);
      i++;
      while (i < n) {
        final String cur = source[i];
        out.write(cur);
        if (cur == r'\' && i + 1 < n) {
          i++;
          out.write(source[i]);
        } else if (cur == quote) {
          i++;
          break;
        }
        i++;
      }
      continue;
    }

    if (allowLineComments && ch == '/' && next == '/') {
      // Avoid stripping scheme URLs like http:// or wss:// outside quotes (rare,
      // mainly catches comments cleanly without hurting regex checks).
      final String prev = i > 0 ? source[i - 1] : '';
      if (prev != ':') {
        i += 2;
        while (i < n && source[i] != '\n') {
          i++;
        }
        continue;
      }
    }

    if (ch == '/' && next == '*') {
      i += 2;
      while (i + 1 < n && !(source[i] == '*' && source[i + 1] == '/')) {
        i++;
      }
      i = (i + 1 < n) ? i + 2 : n;
      out.write(' ');
      continue;
    }

    out.write(ch);
    i++;
  }
  return out.toString();
}

/// Strips HTML `<!-- ... -->` comments.
String stripHtmlComments(String source) {
  return source.replaceAll(RegExp(r'<!--[\s\S]*?-->'), ' ');
}

/// Rule: Extracts ALL URIs from Dart `import`/`export`/`part` directives,
/// including every conditional branch `if (...) '...'` (closes `TRD-006`).
List<String> extractDirectiveUris(String source) {
  final String stripped = stripDartComments(source);
  final List<String> uris = <String>[];
  final int n = stripped.length;
  int i = 0;

  bool isIdentChar(String c) {
    final int code = c.codeUnitAt(0);
    return (code >= 48 && code <= 57) ||
        (code >= 65 && code <= 90) ||
        (code >= 97 && code <= 122) ||
        code == 95 ||
        code == 36;
  }

  while (i < n) {
    final String ch = stripped[i];
    // Skip string literals outside directives so `"import 'dart:io';"` is ignored.
    if (ch == "'" || ch == '"') {
      final bool isTriple = i + 2 < n && stripped[i + 1] == ch && stripped[i + 2] == ch;
      final String delim = isTriple ? '$ch$ch$ch' : ch;
      i += delim.length;
      while (i < n) {
        if (stripped[i] == r'\' && i + 1 < n) {
          i += 2;
          continue;
        }
        if (isTriple) {
          if (i + 2 < n &&
              stripped[i] == ch &&
              stripped[i + 1] == ch &&
              stripped[i + 2] == ch) {
            i += 3;
            break;
          }
        } else if (stripped[i] == ch) {
          i++;
          break;
        }
        i++;
      }
      continue;
    }

    // Only consider directive keywords at start of statement / whitespace / semicolon.
    final bool prevIsBoundary = i == 0 ||
        stripped[i - 1] == '\n' ||
        stripped[i - 1] == '\r' ||
        stripped[i - 1] == ' ' ||
        stripped[i - 1] == '\t' ||
        stripped[i - 1] == ';';
    if (!prevIsBoundary || !isIdentChar(ch)) {
      i++;
      continue;
    }

    final int start = i;
    while (i < n && isIdentChar(stripped[i])) {
      i++;
    }
    final String word = stripped.substring(start, i);
    if (word != 'import' && word != 'export' && word != 'part') {
      continue;
    }

    // Must be followed by whitespace and either a quote or `of`.
    int j = i;
    while (j < n &&
        (stripped[j] == ' ' ||
            stripped[j] == '\t' ||
            stripped[j] == '\n' ||
            stripped[j] == '\r')) {
      j++;
    }
    if (j >= n) break;
    if (word == 'part' &&
        stripped.startsWith('of', j) &&
        j + 2 < n &&
        !isIdentChar(stripped[j + 2])) {
      // Skip `part of ...;`
      while (j < n && stripped[j] != ';') {
        j++;
      }
      i = j + 1;
      continue;
    }
    if (stripped[j] != "'" && stripped[j] != '"') {
      continue;
    }

    // Collect every quoted literal inside the directive until unquoted `;`.
    while (j < n && stripped[j] != ';') {
      final String c = stripped[j];
      if (c == "'" || c == '"') {
        final String quote = c;
        j++;
        final StringBuffer lit = StringBuffer();
        while (j < n) {
          if (stripped[j] == r'\' && j + 1 < n) {
            lit.write(stripped[j + 1]);
            j += 2;
            continue;
          }
          if (stripped[j] == quote) {
            j++;
            break;
          }
          lit.write(stripped[j]);
          j++;
        }
        uris.add(lit.toString());
      } else {
        j++;
      }
    }
    i = j < n ? j + 1 : n;
  }
  return uris;
}

/// Checks if a single file's top N lines include the required PolyForm marker.
bool hasPolyformHeader(String source, GatePolicy policy) {
  final List<String> lines = source.split('\n');
  final String top = lines.take(policy.polyformScanTopLines).join('\n');
  return top.contains(policy.polyformMarker);
}

/// Rule: Repo-wide PolyForm license header check across source & CI files.
List<String> checkPolyformHeaders({
  required Directory repoRoot,
  required GatePolicy policy,
  Map<String, String>? syntheticFiles,
}) {
  final List<String> violations = <String>[];
  if (syntheticFiles != null) {
    syntheticFiles.forEach((String relPath, String content) {
      if (_isPolyformExcluded(relPath, policy)) return;
      if (!hasPolyformHeader(content, policy)) {
        violations.add('$relPath is missing "${policy.polyformMarker}" in top ${policy.polyformScanTopLines} lines.');
      }
    });
    return violations;
  }

  final List<({String dir, Set<String> exts})> scopes = <({String dir, Set<String> exts})>[
    (dir: 'lib', exts: <String>{'.dart'}),
    (dir: 'test', exts: <String>{'.dart'}),
    (dir: 'android', exts: <String>{'.kt', '.java', '.c', '.h', '.kts'}),
    (dir: 'windows/runner', exts: <String>{'.cpp', '.h'}),
    (dir: 'windows/tests', exts: <String>{'.cpp', '.h'}),
    (dir: 'tool/ci', exts: <String>{'.ps1', '.sh', '.dart', '.mjs'}),
  ];

  for (final ({String dir, Set<String> exts}) scope in scopes) {
    final Directory targetDir = Directory(joinPath(repoRoot.path, scope.dir));
    if (!targetDir.existsSync()) continue;
    for (final File file in listFilesByExtensions(targetDir, scope.exts)) {
      final String relPath = relativePath(repoRoot, file);
      if (scope.dir == 'android' &&
          relPath.endsWith('.kts') &&
          !relPath.endsWith('.gradle.kts')) {
        continue;
      }
      if (_isPolyformExcluded(relPath, policy)) continue;
      final String content = file.readAsStringSync();
      if (!hasPolyformHeader(content, policy)) {
        violations.add(
          '$relPath is missing "${policy.polyformMarker}" in top ${policy.polyformScanTopLines} lines.',
        );
      }
    }
  }
  return violations;
}

bool _isPolyformExcluded(String relPath, GatePolicy policy) {
  final String normalized = '/${relPath.replaceAll('\\', '/')}';
  for (final String sub in policy.polyformExcludedSubstrings) {
    if (normalized.contains(sub)) return true;
  }
  return false;
}

/// Rule: Checks non-comment source for hardcoded literal application version strings
/// using numeric token boundaries so unrelated numbers (e.g. `11.0.0` or `1.0.0.1`)
/// do not false-positive while `'1.0.0'` and `'v1.0.0'` are caught (`CI-013`).
List<String> checkNoLiteralVersion({
  required String relPath,
  required String content,
  required String versionName,
}) {
  if (versionName.isEmpty) {
    return <String>['pubspec.yaml versionName is empty.'];
  }
  final String stripped = relPath.endsWith('.dart')
      ? stripDartComments(content)
      : relPath.endsWith('.html')
          ? stripHtmlComments(content)
          : (relPath.endsWith('.js') || relPath.endsWith('.mjs'))
              ? stripJsOrCssComments(content, allowLineComments: true)
              : relPath.endsWith('.css')
                  ? stripJsOrCssComments(content, allowLineComments: false)
                  : content;
  final RegExp versionBoundary = RegExp(
    '(?<![0-9.])${RegExp.escape(versionName)}(?![0-9.])',
  );
  if (versionBoundary.hasMatch(stripped)) {
    return <String>['$relPath contains hardcoded literal version "$versionName".'];
  }
  return const <String>[];
}

/// Rule: Scans `web_frontend/` text files for forbidden network/storage/eval APIs,
/// remote URLs, protocol-relative URLs, mock references, and banned assets.
List<String> checkWebForbiddenContent({
  required String relPath,
  required String rawContent,
  required GatePolicy policy,
}) {
  final List<String> violations = <String>[];
  String codeOnly = relPath.endsWith('.html')
      ? stripHtmlComments(rawContent)
      : relPath.endsWith('.css')
          ? stripJsOrCssComments(rawContent, allowLineComments: false)
          : stripJsOrCssComments(rawContent, allowLineComments: true);

  for (final String allowed in policy.allowedRemoteUrlExceptions) {
    codeOnly = codeOnly.replaceAll(allowed, '');
  }

  if (RegExp(r'https?://', caseSensitive: false).hasMatch(codeOnly)) {
    violations.add('$relPath contains remote HTTP(S) URL.');
  }
  // Catch protocol-relative URLs inside quotes or CSS url(...), e.g. "//cdn.example.com/a.js".
  final RegExp protoRelPattern = RegExp(
    r'''(?:['"(]\s*)//[a-zA-Z0-9][a-zA-Z0-9.-]*\.[a-zA-Z]{2,}''',
  );
  if (protoRelPattern.hasMatch(codeOnly)) {
    violations.add('$relPath contains protocol-relative remote URL.');
  }
  for (final RegExp pat in policy.forbiddenApiPatterns) {
    final Match? m = pat.firstMatch(codeOnly);
    if (m != null) {
      violations.add('$relPath contains forbidden web API/pattern: "${m.group(0)}"');
    }
  }
  if (RegExp(r'(?:mock\.js|api\.mock\.js)', caseSensitive: false).hasMatch(codeOnly)) {
    violations.add('$relPath references forbidden mock.js / api.mock.js.');
  }
  if (RegExp(r'NotoSansSC', caseSensitive: false).hasMatch(codeOnly)) {
    violations.add('$relPath references forbidden NotoSansSC asset.');
  }
  if ((relPath.endsWith('.css') || relPath.endsWith('.html')) &&
      RegExp(r'Noto\s*Sans\s*SC', caseSensitive: false).hasMatch(codeOnly)) {
    violations.add('$relPath references forbidden Noto Sans SC font.');
  }
  return violations;
}

/// Rule: Verifies forbidden file names/extensions are absent from a file list.
List<String> checkForbiddenFileNames({
  required Iterable<String> relPaths,
  required GatePolicy policy,
}) {
  final List<String> violations = <String>[];
  for (final String rel in relPaths) {
    final String lowerName = basenameOf(rel).toLowerCase();
    if (policy.forbiddenFileExactNames.contains(lowerName)) {
      violations.add('Forbidden file present: $rel');
      continue;
    }
    for (final String ext in policy.forbiddenFileExtensions) {
      if (lowerName.endsWith(ext)) {
        violations.add('Forbidden file extension ($ext): $rel');
        break;
      }
    }
  }
  return violations;
}

/// Rule: Validates `THIRD_PARTY_NOTICES.txt` exists at root & bundled asset path
/// and contains all mandatory attribution tokens (and never `OFL.txt` in runtime assets).
List<String> checkThirdPartyNotices({
  required String? rootNoticeContent,
  required String? bundledNoticeContent,
  required Iterable<String> bundledAssetRelPaths,
  required GatePolicy policy,
}) {
  final List<String> violations = <String>[];
  if (rootNoticeContent == null || rootNoticeContent.trim().isEmpty) {
    violations.add('Missing or empty ${policy.noticeRootFile}.');
  }
  if (bundledNoticeContent == null || bundledNoticeContent.trim().isEmpty) {
    violations.add('Missing or empty ${policy.noticeBundledAssetPath}.');
  }
  if (rootNoticeContent != null && bundledNoticeContent != null) {
    if (rootNoticeContent.replaceAll('\r\n', '\n') !=
        bundledNoticeContent.replaceAll('\r\n', '\n')) {
      violations.add(
        '${policy.noticeBundledAssetPath} is out of sync with ${policy.noticeRootFile}.',
      );
    }
    for (final String token in policy.noticeMandatoryTokens) {
      if (!rootNoticeContent.contains(token)) {
        violations.add(
          '${policy.noticeRootFile} is missing mandatory attribution token: "$token".',
        );
      }
    }
  }
  final String forbiddenLower = policy.noticeForbiddenRuntimeName.toLowerCase();
  for (final String assetRel in bundledAssetRelPaths) {
    if (basenameOf(assetRel).toLowerCase() == forbiddenLower) {
      violations.add(
        'Forbidden runtime license filename "$assetRel" (use ${policy.noticeRootFile} instead).',
      );
    }
  }
  return violations;
}

/// Rule: Prevents hardcoded machine-specific absolute paths in tracked CI scripts.
List<String> checkNoHardcodedAbsolutePaths({
  required String relPath,
  required String content,
}) {
  final List<String> violations = <String>[];
  final List<RegExp> patterns = <RegExp>[
    RegExp(r'[A-Za-z]:\\Users\\', caseSensitive: false),
    RegExp(r'[A-Za-z]:[/\\]my_project[/\\]', caseSensitive: false),
    RegExp(r'/Users/[A-Za-z0-9._-]+/'),
    RegExp(r'/home/[A-Za-z0-9._-]+/'),
  ];
  for (final RegExp p in patterns) {
    final Match? m = p.firstMatch(content);
    if (m != null) {
      violations.add('$relPath contains hardcoded machine path fragment: "${m.group(0)}"');
    }
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Progressive Gate Rules (M2..M8) — implemented cleanly now & negative-tested
// in `gate_self_test.dart`; activated in `security_static_invariants_test.dart`
// as each owning module lands.
// ---------------------------------------------------------------------------

/// M2 (`ML2-002` / `SEAM2-001`): Ensures `PeriodiqV2Engine` does not hardcode
/// `cqrCalibrated: true` without checking `cqrBucket >= 0`.
List<String> checkCalibrationTelemetryHonesty(String engineDartSource) {
  final String code = stripDartComments(engineDartSource);
  final List<String> violations = <String>[];
  if (RegExp(r'\bcqrCalibrated\s*:\s*true\b').hasMatch(code)) {
    violations.add('cqrCalibrated must not be hardcoded to true.');
  }
  if (!code.contains('cqrBucket >= 0') && !code.contains('cqrBucket>=0')) {
    violations.add('Calibration telemetry must gate on cqrBucket >= 0.');
  }
  return violations;
}

/// M5 (`SEAM3-001`): Validates `index.html` declares a strict offline `<meta>` CSP
/// with zero inline `<script>` blocks and zero `frame-ancestors`/`unsafe-eval`/remote origins.
List<String> checkIndexHtmlCspAndNoInlineScript(
  String indexHtml,
  GatePolicy policy,
) {
  final List<String> violations = <String>[];
  final String cleaned = stripHtmlComments(indexHtml);

  // Reject any inline <script> without a `src` attribute.
  final RegExp scriptTag = RegExp(
    r'<script\b([^>]*)>([\s\S]*?)</script>',
    caseSensitive: false,
  );
  for (final Match m in scriptTag.allMatches(cleaned)) {
    final String attrs = m.group(1) ?? '';
    final String body = (m.group(2) ?? '').trim();
    final bool hasSrc = RegExp(r'\bsrc\s*=', caseSensitive: false).hasMatch(attrs);
    if (!hasSrc || body.isNotEmpty) {
      violations.add('index.html contains forbidden inline <script> block.');
    }
  }

  final RegExp cspMeta = RegExp(
    r'''<meta\b[^>]*http-equiv\s*=\s*["']Content-Security-Policy["'][^>]*>''',
    caseSensitive: false,
  );
  final Match? metaMatch = cspMeta.firstMatch(cleaned);
  if (metaMatch == null) {
    violations.add('index.html is missing <meta http-equiv="Content-Security-Policy">.');
    return violations;
  }
  final RegExp contentAttr = RegExp(
    r'''content\s*=\s*(?:"([^"]*)"|'([^']*)')''',
    caseSensitive: false,
  );
  final Match? cMatch = contentAttr.firstMatch(metaMatch.group(0)!);
  final String cspValue = cMatch?.group(1) ?? cMatch?.group(2) ?? '';
  if (cspValue.trim().isEmpty) {
    violations.add('index.html CSP meta content attribute is empty.');
    return violations;
  }
  final String cspLower = cspValue.toLowerCase();
  for (final String forbidden in policy.forbiddenCspDirectives) {
    if (cspLower.contains(forbidden.toLowerCase())) {
      violations.add('index.html CSP contains forbidden directive/token: "$forbidden".');
    }
  }
  for (final String requiredToken in policy.requiredCspTokens) {
    if (!cspLower.contains(requiredToken.toLowerCase())) {
      violations.add('index.html CSP is missing required token: "$requiredToken".');
    }
  }
  return violations;
}

/// M5 (`SEAM3-001`): Ensures `bridge.js` consumes & deletes `window.__piqBridgeToken`
/// once, and no other JS file reads or exposes it.
List<String> checkOneShotBridgeTokenContract({
  required String bridgeJs,
  required Map<String, String> otherJsFiles,
}) {
  final List<String> violations = <String>[];
  final String cleanBridge = stripJsOrCssComments(bridgeJs, allowLineComments: true);
  if (!RegExp(r'delete\s+(?:window\.__piqBridgeToken|\(window\)\.__piqBridgeToken)')
      .hasMatch(cleanBridge)) {
    violations.add('bridge.js must immediately delete window.__piqBridgeToken after capture.');
  }
  otherJsFiles.forEach((String relPath, String src) {
    final String cleaned = stripJsOrCssComments(src, allowLineComments: true);
    if (cleaned.contains('__piqBridgeToken')) {
      violations.add('$relPath must not reference __piqBridgeToken outside bridge.js.');
    }
  });
  return violations;
}

/// M6 (`WCB-012` / `RTD-003`): Ensures Windows desktop CJK (`body.piq-shell:lang(zh)`)
/// clamps weights to `400`/`700` without synthetic-bold `500`/`600`/`800`.
List<String> checkDesktopCjkWeightClamp(Map<String, String> cssFiles) {
  final List<String> violations = <String>[];
  bool foundClampSelector = false;
  final RegExp badWeightInZhRule = RegExp(
    r'body\.piq-shell:lang\(zh\)[^{]*\{([^}]*)\}',
    caseSensitive: false,
  );
  final RegExp bareSynthWeight = RegExp(
    r'font-weight\s*:\s*(500|600|800)\b',
    caseSensitive: false,
  );

  cssFiles.forEach((String relPath, String src) {
    final String cleaned = stripJsOrCssComments(src, allowLineComments: false);
    if (cleaned.contains('body.piq-shell:lang(zh)')) {
      foundClampSelector = true;
    }
    for (final Match m in badWeightInZhRule.allMatches(cleaned)) {
      final String body = m.group(1) ?? '';
      final Match? bad = bareSynthWeight.firstMatch(body);
      if (bad != null) {
        violations.add(
          '$relPath sets synthetic-bold font-weight:${bad.group(1)} inside body.piq-shell:lang(zh).',
        );
      }
    }
  });

  if (!foundClampSelector) {
    violations.add(
      'Missing body.piq-shell:lang(zh) CJK weight clamp rule across web_frontend/css/*.css.',
    );
  }
  return violations;
}

/// M6 (`SEAM5-004`): Flags hardcoded English word literals inside CSS `content:` rules.
List<String> checkCssNoEnglishContentLiterals({
  required String relPath,
  required String cssSource,
  Set<String> allowedWords = const <String>{},
}) {
  final List<String> violations = <String>[];
  final String cleaned = stripJsOrCssComments(cssSource, allowLineComments: false);
  final RegExp contentProp = RegExp(
    r'''\bcontent\s*:\s*(?:"([^"]*)"|'([^']*)')''',
    caseSensitive: false,
  );
  final RegExp englishWord = RegExp(r'[A-Za-z]{3,}');
  for (final Match m in contentProp.allMatches(cleaned)) {
    final String val = (m.group(1) ?? m.group(2) ?? '').trim();
    if (val.isEmpty || val.startsWith('\\')) continue;
    for (final Match word in englishWord.allMatches(val)) {
      final String w = word.group(0)!;
      if (!allowedWords.contains(w)) {
        violations.add(
          '$relPath contains hardcoded English CSS content literal: "$val".',
        );
        break;
      }
    }
  }
  return violations;
}

/// M7 (`SEAM1-001` / `TRD-001` / `AND-008` / `AND-011` / `CI-013`): Validates
/// AndroidManifest attributes, XXE/DOCTYPE exclusion, short & fully-qualified
/// component export safety, camera `<uses-feature required="false">`, and D2D
/// backup exclusion XML files.
List<String> checkAndroidManifestAndBackupXml({
  required String manifestXml,
  required String? dataExtractionRulesXml,
  required String? fullBackupContentXml,
  required GatePolicy policy,
}) {
  final List<String> violations = <String>[];
  if (RegExp(r'<!(?:DOCTYPE|ENTITY)\b', caseSensitive: false)
      .hasMatch(manifestXml)) {
    violations.add('AndroidManifest.xml contains forbidden DOCTYPE/ENTITY declaration.');
    return violations;
  }
  final String cleanManifest = stripHtmlComments(manifestXml);

  // Extract <application ...> opening tag attributes
  final Match? appMatch = RegExp(r'<application\b([^>]*)>', caseSensitive: false)
      .firstMatch(cleanManifest);
  if (appMatch == null) {
    violations.add('AndroidManifest.xml missing <application> tag.');
  } else {
    final String attrs = appMatch.group(1) ?? '';
    policy.androidRequiredAppAttributes.forEach((String key, String expected) {
      final RegExp attrPat = RegExp(
        '${RegExp.escape(key)}\\s*=\\s*"([^"]*)"',
      );
      final Match? m = attrPat.firstMatch(attrs);
      if (m == null || m.group(1) != expected) {
        violations.add(
          'AndroidManifest.xml <application> must set $key="$expected".',
        );
      }
    });
  }

  // Exact permission allowlist
  bool declaresCameraPermission = false;
  final RegExp permTag = RegExp(
    r'<uses-permission(?:-[a-z0-9]+)?\b[^>]*android:name\s*=\s*"([^"]+)"',
    caseSensitive: false,
  );
  for (final Match m in permTag.allMatches(cleanManifest)) {
    final String perm = m.group(1)!;
    if (!policy.androidPermissionAllowlist.contains(perm)) {
      violations.add('AndroidManifest.xml declares disallowed permission: $perm');
    }
    if (perm == 'android.permission.CAMERA') {
      declaresCameraPermission = true;
    }
  }

  // Required non-exported components (accepts both short `.Foo` and FQ `appId.Foo`).
  final RegExp anyCompTag = RegExp(
    r'<(?:provider|receiver|service|activity)\b([^>]*)>',
    caseSensitive: false,
  );
  final List<String> compAttrBlocks =
      anyCompTag.allMatches(cleanManifest).map((Match m) => m.group(1) ?? '').toList();
  for (final String comp in policy.androidRequiredNonExportedComponents) {
    final String fqName = comp.startsWith('.')
        ? '${policy.androidApplicationId}$comp'
        : comp;
    bool found = false;
    for (final String attrs in compAttrBlocks) {
      final Match? nameMatch = RegExp(
        r'android:name\s*=\s*(?:"([^"]*)"|' "'" r"([^']*)'" r')',
      ).firstMatch(attrs);
      final String? name = nameMatch?.group(1) ?? nameMatch?.group(2);
      if (name == comp || name == fqName) {
        found = true;
        final Match? expMatch = RegExp(
          r'android:exported\s*=\s*(?:"([^"]*)"|' "'" r"([^']*)'" r')',
        ).firstMatch(attrs);
        final String? exported = expMatch?.group(1) ?? expMatch?.group(2);
        if (exported?.toLowerCase() != 'false') {
          violations.add(
            'AndroidManifest.xml component $name must set android:exported="false".',
          );
        }
      }
    }
    if (!found) {
      violations.add('AndroidManifest.xml missing component declaration: $comp');
    }
  }

  // AND-011: require optional camera & camera.* <uses-feature android:required="false">
  final Set<String> optionalCameraFeatures = <String>{};
  final RegExp featureTag = RegExp(r'<uses-feature\b([^>]*)>', caseSensitive: false);
  for (final Match m in featureTag.allMatches(cleanManifest)) {
    final String attrs = m.group(1) ?? '';
    final Match? nameMatch = RegExp(
      r'android:name\s*=\s*(?:"([^"]*)"|' "'" r"([^']*)'" r')',
    ).firstMatch(attrs);
    final String? featName = nameMatch?.group(1) ?? nameMatch?.group(2);
    if (featName != null &&
        (featName == 'android.hardware.camera' ||
            featName.startsWith('android.hardware.camera.'))) {
      final Match? reqMatch = RegExp(
        r'android:required\s*=\s*(?:"([^"]*)"|' "'" r"([^']*)'" r')',
      ).firstMatch(attrs);
      final String? req = reqMatch?.group(1) ?? reqMatch?.group(2);
      if (req?.toLowerCase() != 'false') {
        violations.add(
          'AndroidManifest.xml <uses-feature android:name="$featName"> must set android:required="false".',
        );
      } else {
        optionalCameraFeatures.add(featName);
      }
    }
  }
  if (declaresCameraPermission) {
    for (final String reqFeat in policy.androidRequiredOptionalCameraFeatures) {
      if (!optionalCameraFeatures.contains(reqFeat)) {
        violations.add(
          'AndroidManifest.xml declares CAMERA permission without <uses-feature android:name="$reqFeat" android:required="false"/>.',
        );
      }
    }
  }

  violations.addAll(
    _checkBackupXml(
      label: 'data_extraction_rules.xml',
      xml: dataExtractionRulesXml,
      requiredSections: const <String>['cloud-backup', 'device-transfer'],
      requiredDomains: policy.androidRequiredExcludedBackupDomains,
    ),
  );
  violations.addAll(
    _checkBackupXml(
      label: 'full_backup_content.xml',
      xml: fullBackupContentXml,
      requiredSections: const <String>['full-backup-content'],
      requiredDomains: policy.androidRequiredExcludedBackupDomains
          .where((String d) => !d.startsWith('device_'))
          .toSet(),
    ),
  );
  return violations;
}

List<String> _checkBackupXml({
  required String label,
  required String? xml,
  required List<String> requiredSections,
  required Set<String> requiredDomains,
}) {
  if (xml == null || xml.trim().isEmpty) {
    return <String>['Missing Android backup exclusion file: res/xml/$label'];
  }
  final List<String> violations = <String>[];
  if (RegExp(r'<!(?:DOCTYPE|ENTITY)\b', caseSensitive: false).hasMatch(xml)) {
    violations.add('$label contains forbidden DOCTYPE/ENTITY declaration.');
    return violations;
  }
  final String cleaned = stripHtmlComments(xml);
  if (RegExp(r'<include\b', caseSensitive: false).hasMatch(cleaned)) {
    violations.add('$label must not contain any <include> tag.');
  }
  for (final String section in requiredSections) {
    final Match? secMatch = RegExp(
      '<$section\\b[^>]*>([\\s\\S]*?)</$section>',
      caseSensitive: false,
    ).firstMatch(cleaned);
    if (secMatch == null) {
      violations.add('$label missing <$section> block.');
      continue;
    }
    final String body = secMatch.group(1) ?? '';
    final Set<String> excludedDomains = RegExp(
      r'<exclude\b[^>]*domain\s*=\s*"([^"]+)"',
      caseSensitive: false,
    )
        .allMatches(body)
        .map((Match m) => m.group(1)!)
        .toSet();
    for (final String domain in requiredDomains) {
      if (!excludedDomains.contains(domain)) {
        violations.add('$label <$section> missing <exclude domain="$domain" .../>.');
      }
    }
  }
  return violations;
}

/// M7 (`AND-001` / `RTD-002`): Ensures `MainActivity.kt` wires API 33+
/// `setRecentsScreenshotEnabled(false)` plus `onPause` / dynamic `FLAG_SECURE`.
List<String> checkAndroidScreenPrivacyHooks(
  String mainActivityKt,
  GatePolicy policy,
) {
  final String cleaned = stripDartComments(mainActivityKt);
  final List<String> violations = <String>[];
  for (final String token in policy.androidRequiredScreenPrivacyTokens) {
    if (!cleaned.contains(token)) {
      violations.add('MainActivity.kt missing required screen privacy hook: $token');
    }
  }
  return violations;
}

/// M7/M8 (`SEAM1-004`): Prevents callers outside `lib/platform/secure_store/`
/// from wiping the entire OS keystore via `_secureStore.deleteAll()`, except
/// the single explicit full 5-point wipe site inside
/// `lib/data/repositories/sqlite_vault_repository.dart::_executeFivePointWipe()`.
List<String> checkNoExternalSecureStoreDeleteAll({
  required String relPath,
  required String dartSource,
}) {
  if (relPath.startsWith('lib/platform/secure_store/')) {
    return const <String>[];
  }
  final String cleaned = stripDartComments(dartSource);
  final List<Match> matches =
      RegExp(r'\b_?secureStore\s*\.\s*deleteAll\s*\(').allMatches(cleaned).toList();
  if (matches.isEmpty) {
    return const <String>[];
  }
  if (relPath == 'lib/data/repositories/sqlite_vault_repository.dart') {
    if (matches.length == 1) {
      final ({int start, int end})? wipeSpan =
          _findMethodBodySpan(cleaned, '_executeFivePointWipe');
      final int offset = matches.single.start;
      if (wipeSpan != null && offset > wipeSpan.start && offset < wipeSpan.end) {
        return const <String>[];
      }
    }
    return <String>[
      '$relPath calls secureStore.deleteAll() ${matches.length} time(s) outside the single allowed _executeFivePointWipe() site.',
    ];
  }
  return <String>[
    '$relPath calls secureStore.deleteAll() directly (use scoped key deletion).',
  ];
}

({int start, int end})? _findMethodBodySpan(String cleanedDart, String methodName) {
  final Match? sig = RegExp(
    '(?:^|\\n)\\s*(?:Future<[^>]+>|void)\\s+${RegExp.escape(methodName)}\\s*\\(',
  ).firstMatch(cleanedDart);
  if (sig == null) return null;
  int i = sig.end - 1;
  int parenDepth = 0;
  while (i < cleanedDart.length) {
    final String ch = cleanedDart[i];
    if (ch == '(') {
      parenDepth++;
    } else if (ch == ')') {
      parenDepth--;
      if (parenDepth == 0) {
        i++;
        break;
      }
    }
    i++;
  }
  while (i < cleanedDart.length && cleanedDart[i] != '{') {
    if (cleanedDart[i] == ';') return null;
    i++;
  }
  if (i >= cleanedDart.length) return null;
  final int bodyStart = i;
  int braceDepth = 0;
  for (int j = bodyStart; j < cleanedDart.length; j++) {
    final String ch = cleanedDart[j];
    // Skip quoted string literals so regex/string braces cannot skew depth.
    if (ch == "'" || ch == '"') {
      final String q = ch;
      j++;
      while (j < cleanedDart.length) {
        if (cleanedDart[j] == r'\') {
          j += 2;
          continue;
        }
        if (cleanedDart[j] == q) break;
        j++;
      }
      continue;
    }
    if (ch == '{') {
      braceDepth++;
    } else if (ch == '}') {
      braceDepth--;
      if (braceDepth == 0) {
        return (start: bodyStart, end: j);
      }
    }
  }
  return null;
}

/// M7/M8 (`TRD-004` / `CI-013`): Ensures `PRIVACY.md` and `PpgCameraHandler.kt`
/// disclose ALL 10 transient optical streaming fields honestly.
const List<String> kPpgEmittedPayloadKeys = <String>[
  'timestampMs',
  'redMean',
  'greenMean',
  'blueMean',
  'saturatedRatio',
  'fingerCovered',
  'aeLocked',
  'elapsedMs',
  'lumaFrame',
  'lumaSize',
];

List<String> checkPpgPrivacyDisclosureSync({
  required String privacyMd,
  required String ppgCameraHandlerKt,
}) {
  final List<String> violations = <String>[];
  for (final String token in kPpgEmittedPayloadKeys) {
    if (!privacyMd.contains(token)) {
      violations.add('PRIVACY.md missing transient PPG disclosure token: $token');
    }
    if (!ppgCameraHandlerKt.contains(token)) {
      violations.add('PpgCameraHandler.kt missing PPG disclosure token: $token');
    }
  }
  return violations;
}

/// M8 (`CI-002` / `CI-012` / `ERR-12`): Bidirectional JS<->Dart JSON-RPC contract
/// gate with explicit host-intercepted & backend-only allowlists and exact route count.
const int kExpectedBridgeRouteCount = 65;

const Set<String> kHostInterceptedMethods = <String>{
  'window.syncTiltPort',
};

const Set<String> kBackendOnlyRoutes = <String>{
  'backup.restoreSnapshot', // Permanent backend-only passphrase-verified recovery RPC per BKR-011 / Council D5.2
};

List<String> checkBidirectionalRpcContract({
  required String dispatcherSource,
  required Map<String, String> jsFiles,
  int expectedRouteCount = kExpectedBridgeRouteCount,
  Set<String> hostInterceptedMethods = kHostInterceptedMethods,
  Set<String> backendOnlyRoutes = kBackendOnlyRoutes,
}) {
  final List<String> violations = <String>[];
  final String cleanDart = stripDartComments(dispatcherSource);
  final Set<String> dartRoutes = RegExp(r"'([a-z]+\.[a-zA-Z]+)'\s*=>")
      .allMatches(cleanDart)
      .map((Match m) => m.group(1)!)
      .toSet();

  if (dartRoutes.length != expectedRouteCount) {
    violations.add(
      'BridgeDispatcher route count mismatch: expected exact $expectedRouteCount routes, found ${dartRoutes.length}.',
    );
  }

  final RegExp jsInvokePattern = RegExp(
    r'''(?:^|[^A-Za-z0-9_$])(?:rpc|invoke)\s*\(\s*['"]([a-z]+\.[a-zA-Z]+)['"]''',
  );
  final Map<String, Set<String>> jsMethodsToFiles = <String, Set<String>>{};
  jsFiles.forEach((String relPath, String rawJs) {
    final String cleanJs = stripJsOrCssComments(rawJs, allowLineComments: true);
    for (final Match m in jsInvokePattern.allMatches(cleanJs)) {
      final String method = m.group(1)!;
      jsMethodsToFiles.putIfAbsent(method, () => <String>{}).add(relPath);
    }
  });
  final Set<String> jsInvokedMethods = jsMethodsToFiles.keys.toSet();

  // Forward check (Dart -> JS): every non-backend-only Dart route must be invoked in JS.
  for (final String route in dartRoutes) {
    if (backendOnlyRoutes.contains(route)) continue;
    if (!jsInvokedMethods.contains(route)) {
      violations.add(
        'Dart BridgeDispatcher route "$route" is not invoked by web_frontend/js/ (and not listed in kBackendOnlyRoutes).',
      );
    }
  }

  // Reverse check (JS -> Dart): every non-host-intercepted JS RPC must exist in Dart.
  for (final String method in jsInvokedMethods) {
    if (hostInterceptedMethods.contains(method)) continue;
    if (!dartRoutes.contains(method)) {
      final String files = jsMethodsToFiles[method]!.join(', ');
      violations.add(
        'JS invokes undeclared RPC method "$method" (in $files) missing from BridgeDispatcher and kHostInterceptedMethods.',
      );
    }
  }

  // Anti-drift allowlist checks
  for (final String route in backendOnlyRoutes) {
    if (!dartRoutes.contains(route)) {
      violations.add(
        'Stale kBackendOnlyRoutes entry "$route" does not exist in BridgeDispatcher.',
      );
    }
  }
  for (final String method in hostInterceptedMethods) {
    if (!jsInvokedMethods.contains(method)) {
      violations.add(
        'Stale kHostInterceptedMethods entry "$method" is not invoked in web_frontend/js/.',
      );
    }
  }
  return violations;
}

/// M8 (`ERR-01` / `CI-008` / `DATA-001`): Enforces 32-bit POSIX FFI ABI safety
/// in `native_file_wiper.dart`:
/// - Every `lookupFunction<...>('open')` MUST bind a `VarArgs<(Uint32,)>` native signature.
/// - 32-bit POSIX (`Abi.androidArm`/`Abi.androidIA32`) branch in `_resolveLseek()`
///   MUST resolve `'lseek64'` and MUST NOT bind bare `'lseek'` to an `Int64` typedef.
List<String> checkFfiWiperAbiContract(String nativeFileWiperSource) {
  final List<String> violations = <String>[];
  final String code = stripDartComments(nativeFileWiperSource);

  // Collect all Dart typedefs so renamed aliases cannot bypass checks.
  final Map<String, String> typedefs = <String, String>{};
  for (final Match m
      in RegExp(r'typedef\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*([^;]+);')
          .allMatches(code)) {
    typedefs[m.group(1)!] = m.group(2)!.trim();
  }

  String resolveNativeSig(String nativeTypeExpr) {
    final String trimmed = nativeTypeExpr.trim();
    return typedefs[trimmed] ?? trimmed;
  }

  // 1) Verify EVERY lookupFunction<NativeT, DartT>('open') uses VarArgs<(Uint32,)>.
  final List<Match> openLookups = RegExp(
    r'''lookupFunction<\s*([^,>]+?)\s*,\s*[^>]+>\s*\(\s*['"]open['"]''',
  ).allMatches(code).toList();
  if (openLookups.isEmpty) {
    // Fallback to checking _PosixOpenNative typedef directly if lookup syntax differs.
    final String? openSig = typedefs['_PosixOpenNative'];
    if (openSig == null) {
      violations.add('native_file_wiper.dart missing POSIX open() FFI binding.');
    } else if (!RegExp(r'VarArgs<\(\s*Uint32\s*,\s*\)>').hasMatch(openSig)) {
      violations.add(
        'native_file_wiper.dart _PosixOpenNative must declare VarArgs<(Uint32,)> for POSIX variadic open().',
      );
    }
  } else {
    for (final Match m in openLookups) {
      final String nativeExpr = m.group(1)!.trim();
      final String resolved = resolveNativeSig(nativeExpr);
      if (!RegExp(r'VarArgs<\(\s*Uint32\s*,\s*\)>').hasMatch(resolved)) {
        violations.add(
          'native_file_wiper.dart binds POSIX open() via "$nativeExpr" without VarArgs<(Uint32,)>.',
        );
      }
    }
  }

  // 2) Forbid unconditional top-level `_lseek = _libc.lookupFunction<...>('lseek')`.
  if (RegExp(
    r'''_lseek\s*=\s*_libc\s*\.\s*lookupFunction<[^>]+>\s*\(\s*['"]lseek['"]''',
  ).hasMatch(code)) {
    violations.add(
      'native_file_wiper.dart must not unconditionally bind bare lseek to Int64 on 32-bit POSIX (use _resolveLseek() with lseek64).',
    );
  }

  // 3) Inspect _resolveLseek() branch structure so swapped branches cannot pass.
  final ({int start, int end})? resolveSpan =
      _findAnyMethodBodySpan(code, '_resolveLseek');
  if (resolveSpan == null) {
    violations.add(
      'native_file_wiper.dart missing _resolveLseek() 32-bit lseek64 ABI dispatcher.',
    );
    return violations;
  }
  final String resolveBody = code.substring(resolveSpan.start, resolveSpan.end);

  // Extract local 32-bit boolean flag names that cover BOTH Abi.androidArm & Abi.androidIA32.
  final Set<String> abi32Vars = <String>{};
  for (final Match m in RegExp(
    r'(?:final\s+)?(?:bool\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*([^;]+);',
  ).allMatches(resolveBody)) {
    final String rhs = m.group(2)!;
    if (rhs.contains('Abi.androidArm') && rhs.contains('Abi.androidIA32')) {
      abi32Vars.add(m.group(1)!);
    }
  }

  bool conditionCovers32BitAndroid(String cond) {
    if (cond.contains('Abi.androidArm') && cond.contains('Abi.androidIA32')) {
      return true;
    }
    for (final String v in abi32Vars) {
      if (RegExp('\\b${RegExp.escape(v)}\\b').hasMatch(cond)) {
        return true;
      }
    }
    return false;
  }

  final List<({String cond, String body})> ifBlocks =
      _extractIfBlocks(resolveBody);
  bool found32BitLseek64Branch = false;

  final RegExp lseekLookupRx = RegExp(
    r'''lookupFunction<\s*([^,>]+?)\s*,\s*[^>]+>\s*\(\s*['"](lseek64|lseek)['"]''',
  );

  for (final ({String cond, String body}) blk in ifBlocks) {
    if (!conditionCovers32BitAndroid(blk.cond)) continue;
    bool bindsLseek64Int64 = false;
    bool bindsBareLseekInt64 = false;
    for (final Match lm in lseekLookupRx.allMatches(blk.body)) {
      final String nativeSig = resolveNativeSig(lm.group(1)!);
      final String sym = lm.group(2)!;
      final bool isInt64 = RegExp(r'\bInt64\b').hasMatch(nativeSig);
      if (sym == 'lseek64' && isInt64) {
        bindsLseek64Int64 = true;
      } else if (sym == 'lseek' && isInt64) {
        bindsBareLseekInt64 = true;
      }
    }
    if (bindsBareLseekInt64) {
      violations.add(
        'native_file_wiper.dart 32-bit Android branch binds bare lseek with Int64 instead of lseek64.',
      );
    }
    if (bindsLseek64Int64 && !bindsBareLseekInt64) {
      found32BitLseek64Branch = true;
    }
  }

  if (!found32BitLseek64Branch) {
    violations.add(
      'native_file_wiper.dart _resolveLseek() must bind POSIX lseek64 (Int64) inside a 32-bit Android (Abi.androidArm & Abi.androidIA32) branch.',
    );
  }
  return violations;
}

({int start, int end})? _findAnyMethodBodySpan(
  String cleanedDart,
  String methodName,
) {
  final Match? sig = RegExp(
    '(?:^|\\n)\\s*(?:static\\s+)?[A-Za-z_][A-Za-z0-9_<>?\\s]*\\s+${RegExp.escape(methodName)}\\s*\\(',
  ).firstMatch(cleanedDart);
  if (sig == null) return null;
  int i = sig.end - 1;
  int parenDepth = 0;
  while (i < cleanedDart.length) {
    final String ch = cleanedDart[i];
    if (ch == '(') {
      parenDepth++;
    } else if (ch == ')') {
      parenDepth--;
      if (parenDepth == 0) {
        i++;
        break;
      }
    }
    i++;
  }
  while (i < cleanedDart.length && cleanedDart[i] != '{') {
    if (cleanedDart[i] == ';') return null;
    i++;
  }
  if (i >= cleanedDart.length) return null;
  final int bodyStart = i;
  int braceDepth = 0;
  for (int j = bodyStart; j < cleanedDart.length; j++) {
    final String ch = cleanedDart[j];
    if (ch == "'" || ch == '"') {
      final String q = ch;
      j++;
      while (j < cleanedDart.length) {
        if (cleanedDart[j] == r'\') {
          j += 2;
          continue;
        }
        if (cleanedDart[j] == q) break;
        j++;
      }
      continue;
    }
    if (ch == '{') {
      braceDepth++;
    } else if (ch == '}') {
      braceDepth--;
      if (braceDepth == 0) {
        return (start: bodyStart, end: j);
      }
    }
  }
  return null;
}

List<({String cond, String body})> _extractIfBlocks(String src) {
  final List<({String cond, String body})> blocks =
      <({String cond, String body})>[];
  final RegExp ifRx = RegExp(r'\bif\s*\(');
  for (final Match m in ifRx.allMatches(src)) {
    int i = m.end - 1;
    int parenDepth = 0;
    final int condStart = m.end;
    int condEnd = -1;
    while (i < src.length) {
      final String ch = src[i];
      if (ch == "'" || ch == '"') {
        final String q = ch;
        i++;
        while (i < src.length) {
          if (src[i] == r'\') {
            i += 2;
            continue;
          }
          if (src[i] == q) break;
          i++;
        }
        i++;
        continue;
      }
      if (ch == '(') {
        parenDepth++;
      } else if (ch == ')') {
        parenDepth--;
        if (parenDepth == 0) {
          condEnd = i;
          i++;
          break;
        }
      }
      i++;
    }
    if (condEnd == -1) continue;
    while (i < src.length &&
        (src[i] == ' ' || src[i] == '\t' || src[i] == '\n' || src[i] == '\r')) {
      i++;
    }
    if (i >= src.length || src[i] != '{') continue;
    final int bodyStart = i;
    int braceDepth = 0;
    int bodyEnd = -1;
    for (int j = bodyStart; j < src.length; j++) {
      final String ch = src[j];
      if (ch == "'" || ch == '"') {
        final String q = ch;
        j++;
        while (j < src.length) {
          if (src[j] == r'\') {
            j += 2;
            continue;
          }
          if (src[j] == q) break;
          j++;
        }
        continue;
      }
      if (ch == '{') {
        braceDepth++;
      } else if (ch == '}') {
        braceDepth--;
        if (braceDepth == 0) {
          bodyEnd = j;
          break;
        }
      }
    }
    if (bodyEnd != -1) {
      blocks.add((
        cond: src.substring(condStart, condEnd),
        body: src.substring(bodyStart + 1, bodyEnd),
      ));
    }
  }
  return blocks;
}

/// M8 (`L-11` / `CI-005`): Enforces flat CSS compatibility across all WebView versions:
/// forbids native CSS style-rule nesting (breaks WebView <120), nested @media/@supports
/// inside style rules (breaks WebView <112), and unbalanced comments/strings/parens/braces.
List<String> checkCssFlatCompatibility({
  required String relPath,
  required String cssSource,
}) {
  final List<String> violations = <String>[];
  final List<({bool isGroup, bool isKf, String hdr})> stack =
      <({bool isGroup, bool isKf, String hdr})>[];
  final StringBuffer buf = StringBuffer();
  bool inComment = false;
  String? quote;
  int parenDepth = 0;
  int trueNested = 0;
  int nestedAtRules = 0;
  final List<String> sampleNested = <String>[];

  for (int i = 0; i < cssSource.length; i++) {
    final String c = cssSource[i];
    final String n = i + 1 < cssSource.length ? cssSource[i + 1] : '';
    if (inComment) {
      if (c == '*' && n == '/') {
        inComment = false;
        i++;
      }
      continue;
    }
    if (quote != null) {
      if (c == '\\') {
        i++;
        continue;
      }
      if (c == quote) quote = null;
      continue;
    }
    if (c == '/' && n == '*') {
      inComment = true;
      i++;
      continue;
    }
    if (c == '"' || c == "'") {
      quote = c;
      continue;
    }
    if (c == '(') {
      parenDepth++;
    } else if (c == ')') {
      parenDepth--;
      if (parenDepth < 0) {
        violations.add('$relPath has unmatched closing parenthesis at offset $i.');
        return violations;
      }
    }
    if (parenDepth == 0 && c == '{') {
      final String raw = buf.toString();
      final int semiIdx = raw.lastIndexOf(';');
      final String hdr =
          (semiIdx >= 0 ? raw.substring(semiIdx + 1) : raw).trim();
      if (stack.isNotEmpty) {
        final ({bool isGroup, bool isKf, String hdr}) top = stack.last;
        if (!top.isGroup && !top.isKf) {
          if (hdr.startsWith('@')) {
            nestedAtRules++;
          } else {
            trueNested++;
          }
          if (sampleNested.length < 5) sampleNested.add(hdr);
        }
      }
      final String lower = hdr.toLowerCase();
      final bool isKf = lower.startsWith('@keyframes ') ||
          lower.startsWith('@-webkit-keyframes ');
      final bool isGroup = lower.startsWith('@media') ||
          lower.startsWith('@supports') ||
          lower.startsWith('@container') ||
          lower.startsWith('@layer') ||
          lower.startsWith('@scope') ||
          lower.startsWith('@starting-style');
      stack.add((isGroup: isGroup, isKf: isKf, hdr: hdr));
      buf.clear();
    } else if (parenDepth == 0 && c == '}') {
      if (stack.isEmpty) {
        violations.add('$relPath has unmatched closing brace at offset $i.');
        return violations;
      }
      stack.removeLast();
      buf.clear();
    } else if (parenDepth == 0 && c == ';') {
      buf.clear();
    } else {
      buf.write(c);
    }
  }

  if (inComment) violations.add('$relPath has an unclosed /* comment.');
  if (quote != null) violations.add('$relPath has an unclosed string literal.');
  if (parenDepth != 0) violations.add('$relPath has unclosed "(".');
  if (stack.isNotEmpty) violations.add('$relPath has unclosed "{".');
  if (trueNested > 0) {
    violations.add(
      '$relPath must not use native CSS style-rule nesting (breaks WebView <120). Samples: $sampleNested',
    );
  }
  if (nestedAtRules > 0) {
    violations.add(
      '$relPath must not nest @media/@supports/@container inside style rules (breaks WebView <112). Samples: $sampleNested',
    );
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Path & filesystem helpers
// ---------------------------------------------------------------------------

List<File> listFilesByExtensions(Directory dir, Set<String> extensions) {
  if (!dir.existsSync()) return const <File>[];
  return dir
      .listSync(recursive: true)
      .whereType<File>()
      .where((File f) {
        final String lower = f.path.toLowerCase();
        return extensions.any(lower.endsWith);
      })
      .toList()
    ..sort((File a, File b) => a.path.compareTo(b.path));
}

String joinPath(String base, String child) {
  final String normalizedBase =
      base.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
  final String normalizedChild =
      child.replaceAll('\\', '/').replaceAll(RegExp(r'^/+'), '');
  return '$normalizedBase/$normalizedChild';
}

String relativePath(Directory root, File file) {
  final String rootPath =
      root.path.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
  final String filePath = file.path.replaceAll('\\', '/');
  return filePath.startsWith('$rootPath/')
      ? filePath.substring(rootPath.length + 1)
      : filePath;
}

String basenameOf(String path) {
  final String normalized = path.replaceAll('\\', '/');
  final int idx = normalized.lastIndexOf('/');
  return idx == -1 ? normalized : normalized.substring(idx + 1);
}

String dirnameOf(String path) {
  final String normalized = path.replaceAll('\\', '/');
  final int idx = normalized.lastIndexOf('/');
  return idx == -1 ? '' : normalized.substring(0, idx);
}
