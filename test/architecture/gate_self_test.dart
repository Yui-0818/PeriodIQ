// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'gate_rules.dart';

void main() {
  final Directory repoRoot = Directory.current;
  final GatePolicy policy = GatePolicy.loadFromRepoRoot(repoRoot);

  group('Gate 1 Anti-Tautology Negative Self-Tests (every rule MUST catch poison)', () {
    test('extractDirectiveUris catches multi-branch conditional imports & ignores strings/comments', () {
      const String sample = '''
// import 'commented_out.dart';
/* nested /* import 'nested_comment.dart'; */ */
import 'stub.dart'
    if (dart.library.io) 'dart:io'
    if (dart.library.ffi) 'dart:ffi' as impl;
export 'a.dart'
    if (dart.library.html) 'dart:html'
    show Foo;
part 'part_file.g.dart';
part of 'parent_lib.dart';
const String decoy = "import 'dart:io';";
''';
      final List<String> uris = extractDirectiveUris(sample);
      expect(uris, contains('stub.dart'));
      expect(uris, contains('dart:io'));
      expect(uris, contains('dart:ffi'));
      expect(uris, contains('a.dart'));
      expect(uris, contains('dart:html'));
      expect(uris, contains('part_file.g.dart'));
      expect(uris, isNot(contains('commented_out.dart')));
      expect(uris, isNot(contains('nested_comment.dart')));
      expect(uris, isNot(contains('parent_lib.dart')));
      expect(uris.where((String u) => u == 'dart:io').length, equals(1));
    });

    test('checkDependencyAllowlist rejects unknown transitive & telemetry packages', () {
      const String badYaml = '''
dependencies:
  flutter:
    sdk: flutter
  evil_http: ^1.0.0
dev_dependencies:
  flutter_test:
    sdk: flutter
''';
      const String badLock = '''
packages:
  evil_telemetry:
    dependency: transitive
    version: "1.0.0"
  flutter:
    dependency: "direct main"
    version: "0.0.0"
''';
      final List<String> violations = checkDependencyAllowlist(
        pubspecYaml: badYaml,
        pubspecLock: badLock,
        policy: policy,
      );
      expect(violations.any((String v) => v.contains('evil_http')), isTrue);
      expect(violations.any((String v) => v.contains('evil_telemetry')), isTrue);
    });

    test('checkPolyformHeaders rejects missing header in .kt, .cpp (runner & windows/tests), .sh', () {
      final List<String> violations = checkPolyformHeaders(
        repoRoot: repoRoot,
        policy: policy,
        syntheticFiles: <String, String>{
          'android/app/Foo.kt': 'package demo\nclass Foo {}',
          'windows/runner/bar.cpp': '#include <windows.h>\nint x = 0;',
          'windows/tests/no_header.cpp': '#include <cstdio>\nint main() { return 0; }',
          'tool/ci/baz.sh': '#!/usr/bin/env bash\necho hi',
          'tool/ci/good.sh':
              '#!/usr/bin/env bash\n# PolyForm Noncommercial License 1.0.0\necho ok',
        },
      );
      expect(violations.any((String v) => v.contains('Foo.kt')), isTrue);
      expect(violations.any((String v) => v.contains('bar.cpp')), isTrue);
      expect(violations.any((String v) => v.contains('windows/tests/no_header.cpp')), isTrue);
      expect(violations.any((String v) => v.contains('baz.sh')), isTrue);
      expect(violations.any((String v) => v.contains('good.sh')), isFalse);
    });

    test('checkNoLiteralVersion uses token boundaries & ignores comments', () {
      expect(
        checkNoLiteralVersion(
          relPath: 'lib/app/foo.dart',
          content: "/// doc comment 9.9.9\nconst String x = 'ok';\n",
          versionName: '9.9.9',
        ),
        isEmpty,
      );
      expect(
        checkNoLiteralVersion(
          relPath: 'lib/app/foo.dart',
          content: "const String x = '9.9.9';\n",
          versionName: '9.9.9',
        ),
        isNotEmpty,
      );
      expect(
        checkNoLiteralVersion(
          relPath: 'web_frontend/js/a.js',
          content: "const v = 'v9.9.9';\n",
          versionName: '9.9.9',
        ),
        isNotEmpty,
      );
      expect(
        checkNoLiteralVersion(
          relPath: 'web_frontend/js/a.js',
          content: "const unrelated = '19.9.9'; const sub = '9.9.9.1';\n",
          versionName: '9.9.9',
        ),
        isEmpty,
      );
    });

    test('checkWebForbiddenContent catches every banned network/storage/eval API', () {
      final List<String> poisonSamples = <String>[
        "fetch('/api')",
        'new XMLHttpRequest()',
        "new WebSocket('wss://evil.example/ws')",
        "new EventSource('/stream')",
        "indexedDB.open('db')",
        "caches.open('v1')",
        "navigator.sendBeacon('/log', 'x')",
        "eval('1+1')",
        "new Function('return 1')",
        "const u = 'ws://127.0.0.1:8080';",
        "const s = '//cdn.example.com/lib.js';",
        "localStorage.setItem('a', 'b')",
        "sessionStorage.getItem('a')",
        "document.cookie = 'a=1'",
        "@import url('evil.css');",
        "const r = 'https://example.com';",
      ];
      for (final String poison in poisonSamples) {
        final String ext = poison.startsWith('@import') ? 'a.css' : 'a.js';
        final List<String> v = checkWebForbiddenContent(
          relPath: 'web_frontend/$ext',
          rawContent: poison,
          policy: policy,
        );
        expect(v, isNotEmpty, reason: 'Rule failed to catch poison: $poison');
      }

      // Clean SVG xmlns must still pass.
      expect(
        checkWebForbiddenContent(
          relPath: 'web_frontend/index.html',
          rawContent: '<svg xmlns="http://www.w3.org/2000/svg"></svg>',
          policy: policy,
        ),
        isEmpty,
      );
    });

    test('checkForbiddenFileNames catches db, keystore, OFL.txt, mock.js', () {
      final List<String> v = checkForbiddenFileNames(
        relPaths: const <String>[
          'data/app.db',
          'keys/prod.jks',
          'assets/OFL.txt',
          'web_frontend/js/mock.js',
          'assets/notices/THIRD_PARTY_NOTICES.txt',
        ],
        policy: policy,
      );
      expect(v.length, equals(4));
    });

    test('checkThirdPartyNotices catches missing tokens, drift, and OFL.txt', () {
      final List<String> v = checkThirdPartyNotices(
        rootNoticeContent: 'Inter only',
        bundledNoticeContent: 'Drifted copy',
        bundledAssetRelPaths: const <String>['assets/fonts/OFL.txt'],
        policy: policy,
      );
      expect(v.any((String s) => s.contains('out of sync')), isTrue);
      expect(v.any((String s) => s.contains('sqlite3mc')), isTrue);
      expect(v.any((String s) => s.contains('WebView2')), isTrue);
      expect(v.any((String s) => s.contains('OFL.txt')), isTrue);
    });

    test('checkNoHardcodedAbsolutePaths catches Windows and POSIX user paths', () {
      expect(
        checkNoHardcodedAbsolutePaths(
          relPath: 'tool/ci/bad.ps1',
          content: r'$p = "D:\my_project\PeriodIQ\coding"',
        ),
        isNotEmpty,
      );
      expect(
        checkNoHardcodedAbsolutePaths(
          relPath: 'tool/ci/bad.sh',
          content: 'DIR=/home/alice/work',
        ),
        isNotEmpty,
      );
    });

    // Future M2..M8 progressive rule negative tests
    test('M2 checkCalibrationTelemetryHonesty catches fake calibrated=true', () {
      expect(
        checkCalibrationTelemetryHonesty('return Trace(cqrCalibrated: true);'),
        isNotEmpty,
      );
      expect(
        checkCalibrationTelemetryHonesty(
          'final bool cal = !isFallback && finalPred.cqrBucket >= 0;',
        ),
        isEmpty,
      );
    });

    test('M5 checkIndexHtmlCspAndNoInlineScript catches inline script, unsafe-eval, frame-ancestors, remote origins', () {
      const String badHtml = '''
<html><head>
<meta http-equiv="Content-Security-Policy" content="default-src 'self' https:; script-src 'self' 'unsafe-eval'; frame-ancestors 'none'">
<script>window.x = 1;</script>
</head></html>
''';
      final List<String> v = checkIndexHtmlCspAndNoInlineScript(badHtml, policy);
      expect(v.any((String s) => s.contains('inline <script>')), isTrue);
      expect(v.any((String s) => s.contains('unsafe-eval')), isTrue);
      expect(v.any((String s) => s.contains('https:')), isTrue);
      expect(v.any((String s) => s.contains('frame-ancestors')), isTrue);

      const String goodHtml = '''
<html><head>
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<script src="js/core/boot.js"></script>
</head></html>
''';
      expect(checkIndexHtmlCspAndNoInlineScript(goodHtml, policy), isEmpty);
    });

    test('M5 checkOneShotBridgeTokenContract catches missing delete and external leak', () {
      final List<String> v = checkOneShotBridgeTokenContract(
        bridgeJs: 'const tok = window.__piqBridgeToken;',
        otherJsFiles: <String, String>{
          'web_frontend/js/pages/evil.js': 'send(window.__piqBridgeToken);',
        },
      );
      expect(v.length, equals(2));

      expect(
        checkOneShotBridgeTokenContract(
          bridgeJs:
              'const tok = window.__piqBridgeToken; delete window.__piqBridgeToken;',
          otherJsFiles: <String, String>{
            'web_frontend/js/pages/ok.js': 'console.log(1);',
          },
        ),
        isEmpty,
      );
    });

    test('M6 checkDesktopCjkWeightClamp catches missing clamp and bare 600 weight', () {
      expect(
        checkDesktopCjkWeightClamp(<String, String>{
          'web_frontend/css/base.css': 'body{font-weight:400}',
        }),
        isNotEmpty,
      );
      expect(
        checkDesktopCjkWeightClamp(<String, String>{
          'web_frontend/css/base.css':
              'body.piq-shell:lang(zh){font-weight:600}',
        }),
        isNotEmpty,
      );
      expect(
        checkDesktopCjkWeightClamp(<String, String>{
          'web_frontend/css/base.css':
              'body.piq-shell:lang(zh){--fw-semi:700;font-weight:400}',
        }),
        isEmpty,
      );
    });

    test('M6 checkCssNoEnglishContentLiterals catches hardcoded English words', () {
      expect(
        checkCssNoEnglishContentLiterals(
          relPath: 'web_frontend/css/auth.css',
          cssSource: '.x::after{content:"Invalid password";}',
        ),
        isNotEmpty,
      );
      expect(
        checkCssNoEnglishContentLiterals(
          relPath: 'web_frontend/css/auth.css',
          cssSource: '.x::after{content:"—";}',
        ),
        isEmpty,
      );
    });

    test('M7 checkAndroidManifestAndBackupXml catches DOCTYPE, FQ components, camera uses-feature, allowBackup, permissions, exported, and missing XML excludes', () {
      const String badManifest = '''
<manifest>
  <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
  <uses-permission android:name="android.permission.CAMERA" />
  <application android:allowBackup="true">
    <provider android:name="io.github.yui0818.periodiq.ExportShareProvider" android:exported="true" />
    <receiver android:name=".ReminderReceiver" android:exported="false" />
  </application>
</manifest>
''';
      final List<String> v = checkAndroidManifestAndBackupXml(
        manifestXml: badManifest,
        dataExtractionRulesXml:
            '<data-extraction-rules><cloud-backup><include domain="file"/></cloud-backup></data-extraction-rules>',
        fullBackupContentXml: null,
        policy: policy,
      );
      expect(v.any((String s) => s.contains('ACCESS_NETWORK_STATE')), isTrue);
      expect(v.any((String s) => s.contains('allowBackup')), isTrue);
      expect(v.any((String s) => s.contains('usesCleartextTraffic')), isTrue);
      expect(v.any((String s) => s.contains('ExportShareProvider')), isTrue);
      expect(v.any((String s) => s.contains('android.hardware.camera')), isTrue);
      expect(v.any((String s) => s.contains('<include>')), isTrue);
      expect(v.any((String s) => s.contains('full_backup_content.xml')), isTrue);

      // DOCTYPE/ENTITY injection rejected fail-closed
      final List<String> xxeHits = checkAndroidManifestAndBackupXml(
        manifestXml: '<!DOCTYPE manifest><manifest><application /></manifest>',
        dataExtractionRulesXml: '<data-extraction-rules/>',
        fullBackupContentXml: '<full-backup-content/>',
        policy: policy,
      );
      expect(xxeHits.any((String s) => s.contains('DOCTYPE')), isTrue);
    });

    test('M7 checkAndroidScreenPrivacyHooks catches missing and commented-out hooks', () {
      expect(
        checkAndroidScreenPrivacyHooks('class MainActivity {}', policy).length,
        equals(policy.androidRequiredScreenPrivacyTokens.length),
      );
      const String commentedOut = '''
class MainActivity {
  // setRecentsScreenshotEnabled(false)
  /* override fun onPause() { window.addFlags(FLAG_SECURE) } */
}
''';
      expect(
        checkAndroidScreenPrivacyHooks(commentedOut, policy).length,
        equals(policy.androidRequiredScreenPrivacyTokens.length),
      );
    });

    test('M7 checkNoExternalSecureStoreDeleteAll allows ONLY single _executeFivePointWipe site', () {
      expect(
        checkNoExternalSecureStoreDeleteAll(
          relPath: 'lib/data/repositories/vault_repo.dart',
          dartSource: 'await _secureStore.deleteAll();',
        ),
        isNotEmpty,
      );
      expect(
        checkNoExternalSecureStoreDeleteAll(
          relPath: 'lib/data/repositories/sqlite_vault_repository.dart',
          dartSource: '''
Future<void> changePassphrase() async {
  await _secureStore.deleteAll();
}
Future<void> _executeFivePointWipe() async {
  final x = 1;
}
''',
        ),
        isNotEmpty,
      );
      expect(
        checkNoExternalSecureStoreDeleteAll(
          relPath: 'lib/data/repositories/sqlite_vault_repository.dart',
          dartSource: '''
Future<void> _executeFivePointWipe() async {
  await _secureStore.deleteAll();
  await _secureStore.deleteAll();
}
''',
        ),
        isNotEmpty,
      );
      expect(
        checkNoExternalSecureStoreDeleteAll(
          relPath: 'lib/data/repositories/sqlite_vault_repository.dart',
          dartSource: '''
Future<void> _executeFivePointWipe() async {
  try {
    await _secureStore.deleteAll();
  } catch (_) {}
}
''',
        ),
        isEmpty,
      );
      expect(
        checkNoExternalSecureStoreDeleteAll(
          relPath: 'lib/platform/secure_store/memory_secure_store.dart',
          dartSource: 'await _secureStore.deleteAll();',
        ),
        isEmpty,
      );
    });

    test('M7/M8 checkPpgPrivacyDisclosureSync catches missing keys across all 10 emitted PPG fields', () {
      expect(
        checkPpgPrivacyDisclosureSync(
          privacyMd: 'Only scalar redMean',
          ppgCameraHandlerKt: 'KDoc redMean only',
        ).length,
        equals((kPpgEmittedPayloadKeys.length - 1) * 2),
      );
      final String allKeys = kPpgEmittedPayloadKeys.join(', ');
      expect(
        checkPpgPrivacyDisclosureSync(
          privacyMd: 'Emits $allKeys in RAM only.',
          ppgCameraHandlerKt: 'Emits $allKeys transiently.',
        ),
        isEmpty,
      );
      // Removing a single key (e.g. aeLocked) must fail closed
      final String missingOne = allKeys.replaceAll('aeLocked', 'omitted');
      expect(
        checkPpgPrivacyDisclosureSync(
          privacyMd: missingOne,
          ppgCameraHandlerKt: allKeys,
        ).any((String s) => s.contains('aeLocked')),
        isTrue,
      );
    });

    test('M8 checkBidirectionalRpcContract catches ghost JS RPCs, unregistered Dart routes, and route count drift', () {
      const String sampleDispatcher = '''
      switch (method) {
        'app.info' => _handleAppInfo(),
        'backup.restoreSnapshot' => _handleRestore(),
      }
      ''';
      // Clean bidirectional match (2 Dart routes: 1 JS-invoked + 1 backend-only, plus 1 host-intercepted JS call)
      expect(
        checkBidirectionalRpcContract(
          dispatcherSource: sampleDispatcher,
          jsFiles: const <String, String>{
            'web_frontend/js/a.js':
                "rpc('app.info', {}); PIQCore.invoke('window.syncTiltPort', {});",
          },
          expectedRouteCount: 2,
        ),
        isEmpty,
      );

      // Poison 1: JS invokes undeclared rpc('foo.ghost')
      final List<String> ghostHits = checkBidirectionalRpcContract(
        dispatcherSource: sampleDispatcher,
        jsFiles: const <String, String>{
          'web_frontend/js/a.js':
              "rpc('app.info', {}); rpc('foo.ghost', {}); PIQCore.invoke('window.syncTiltPort', {});",
        },
        expectedRouteCount: 2,
      );
      expect(ghostHits.any((String s) => s.contains('foo.ghost')), isTrue);

      // Poison 2: Dart exposes unregistered route not invoked by JS + route count drift
      const String extraRouteDispatcher = '''
      switch (method) {
        'app.info' => _handleAppInfo(),
        'app.orphan' => _handleOrphan(),
        'backup.restoreSnapshot' => _handleRestore(),
      }
      ''';
      final List<String> orphanHits = checkBidirectionalRpcContract(
        dispatcherSource: extraRouteDispatcher,
        jsFiles: const <String, String>{
          'web_frontend/js/a.js':
              "rpc('app.info', {}); PIQCore.invoke('window.syncTiltPort', {});",
        },
        expectedRouteCount: 2,
      );
      expect(orphanHits.any((String s) => s.contains('app.orphan')), isTrue);
      expect(orphanHits.any((String s) => s.contains('route count mismatch')), isTrue);
    });

    test('M8 checkFfiWiperAbiContract catches bare lseek, swapped 32-bit branch, and renamed non-VarArgs open()', () {
      const String badWiper = '''
typedef _PosixOpenNative = Int32 Function(Pointer<Utf8> path, Int32 flags, Uint32 mode);
typedef _PosixLseekNative = Int64 Function(Int32 fd, Int64 offset, Int32 whence);
static final _open = _libc.lookupFunction<_PosixOpenNative, _PosixOpenDart>('open');
static final _lseek = _libc.lookupFunction<_PosixLseekNative, _PosixLseekDart>('lseek');
''';
      final List<String> badHits = checkFfiWiperAbiContract(badWiper);
      expect(badHits.any((String s) => s.contains('VarArgs')), isTrue);
      expect(badHits.any((String s) => s.contains('bare lseek')), isTrue);

      // Poison: swapped branch binds bare 'lseek' (Int64) on 32-bit Android and 'lseek64' in fallback!
      const String swappedBranchWiper = '''
typedef _PosixOpenNative = Int32 Function(Pointer<Utf8> path, Int32 flags, VarArgs<(Uint32,)>);
typedef _PosixLseekNative = Int64 Function(Int32 fd, Int64 offset, Int32 whence);
static final _open = _libc.lookupFunction<_PosixOpenNative, _PosixOpenDart>('open', isLeaf: true);
static final _PosixLseekDart _lseek = _resolveLseek();
static _PosixLseekDart _resolveLseek() {
  final abi = Abi.current();
  if (abi == Abi.androidArm || abi == Abi.androidIA32) {
    return _libc.lookupFunction<_PosixLseekNative, _PosixLseekDart>('lseek', isLeaf: true);
  }
  return _libc.lookupFunction<_PosixLseekNative, _PosixLseekDart>('lseek64', isLeaf: true);
}
''';
      final List<String> swappedHits = checkFfiWiperAbiContract(swappedBranchWiper);
      expect(
        swappedHits.any((String s) => s.contains('32-bit Android branch binds bare lseek')),
        isTrue,
      );

      // Poison: decoy _PosixOpenNative declared, but actual open lookup uses renamed non-VarArgs typedef!
      const String renamedOpenWiper = '''
typedef _PosixOpenNative = Int32 Function(Pointer<Utf8> path, Int32 flags, VarArgs<(Uint32,)>);
typedef _PosixOpenBad = Int32 Function(Pointer<Utf8> path, Int32 flags, Uint32 mode);
typedef _PosixLseekNative = Int64 Function(Int32 fd, Int64 offset, Int32 whence);
static final _open = _libc.lookupFunction<_PosixOpenBad, _PosixOpenDart>('open', isLeaf: true);
static final _PosixLseekDart _lseek = _resolveLseek();
static _PosixLseekDart _resolveLseek() {
  final abi = Abi.current();
  if (abi == Abi.androidArm || abi == Abi.androidIA32) {
    return _libc.lookupFunction<_PosixLseekNative, _PosixLseekDart>('lseek64', isLeaf: true);
  }
  return _libc.lookupFunction<_PosixLseekNative, _PosixLseekDart>('lseek', isLeaf: true);
}
''';
      final List<String> renamedHits = checkFfiWiperAbiContract(renamedOpenWiper);
      expect(
        renamedHits.any((String s) => s.contains('_PosixOpenBad') && s.contains('VarArgs')),
        isTrue,
      );

      const String goodWiper = '''
typedef _PosixOpenNative = Int32 Function(Pointer<Utf8> path, Int32 flags, VarArgs<(Uint32,)>);
typedef _PosixLseekNative = Int64 Function(Int32 fd, Int64 offset, Int32 whence);
static final _open = _libc.lookupFunction<_PosixOpenNative, _PosixOpenDart>('open', isLeaf: true);
static final _PosixLseekDart _lseek = _resolveLseek();
static _PosixLseekDart _resolveLseek() {
  final abi = Abi.current();
  if (abi == Abi.androidArm || abi == Abi.androidIA32) {
    return _libc.lookupFunction<_PosixLseekNative, _PosixLseekDart>('lseek64', isLeaf: true);
  }
  return _libc.lookupFunction<_PosixLseekNative, _PosixLseekDart>('lseek', isLeaf: true);
}
''';
      expect(checkFfiWiperAbiContract(goodWiper), isEmpty);
    });

    test('M8 checkCssFlatCompatibility catches nested CSS style rules and nested @media', () {
      expect(
        checkCssFlatCompatibility(
          relPath: 'poison_nest.css',
          cssSource: '.a { color: #fff; .b { color: red; } }',
        ).any((String s) => s.contains('style-rule nesting')),
        isTrue,
      );
      expect(
        checkCssFlatCompatibility(
          relPath: 'poison_media.css',
          cssSource: '.a { @media (min-width: 600px) { color: red; } }',
        ).any((String s) => s.contains('nest @media')),
        isTrue,
      );
      expect(
        checkCssFlatCompatibility(
          relPath: 'clean.css',
          cssSource: '@media (min-width: 600px) { .a { color: #fff; } } @keyframes k { from { opacity: 0; } to { opacity: 1; } }',
        ),
        isEmpty,
      );
    });
  });
}
