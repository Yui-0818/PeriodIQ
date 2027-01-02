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

  group('Gate 1 — Active Static Security & Compliance Invariants', () {
    test('polyform copyright headers present across lib/, test/, android/, windows/runner/, windows/tests/, tool/ci/', () {
      if (!(kModuleGateFlags['polyformHeaders'] ?? false)) return;
      final List<String> violations = checkPolyformHeaders(
        repoRoot: repoRoot,
        policy: policy,
      );
      expect(violations, isEmpty, reason: violations.join('\n'));
    });

    test('native_file_wiper.dart enforces 32-bit POSIX lseek64 & VarArgs open() FFI ABI (ERR-01 / CI-008)', () {
      final File wiperFile = File(
        joinPath(repoRoot.path, 'lib/platform/storage/native_file_wiper.dart'),
      );
      expect(wiperFile.existsSync(), isTrue);
      final List<String> violations = checkFfiWiperAbiContract(
        wiperFile.readAsStringSync(),
      );
      expect(violations, isEmpty, reason: violations.join('\n'));
    });

    test('third-party notices exist, stay synced, carry mandatory tokens, and avoid OFL.txt in runtime assets', () {
      if (!(kModuleGateFlags['noticeBundleIntegrity'] ?? false)) return;
      final File rootNotice = File(joinPath(repoRoot.path, policy.noticeRootFile));
      final File bundledNotice =
          File(joinPath(repoRoot.path, policy.noticeBundledAssetPath));
      final Directory webFontsDir =
          Directory(joinPath(repoRoot.path, 'web_frontend'));
      final List<String> bundledAssetRelPaths = <String>[
        if (bundledNotice.existsSync()) policy.noticeBundledAssetPath,
        if (webFontsDir.existsSync())
          ...webFontsDir
              .listSync(recursive: true)
              .whereType<File>()
              .map((File f) => relativePath(repoRoot, f)),
      ];
      final List<String> violations = checkThirdPartyNotices(
        rootNoticeContent:
            rootNotice.existsSync() ? rootNotice.readAsStringSync() : null,
        bundledNoticeContent:
            bundledNotice.existsSync() ? bundledNotice.readAsStringSync() : null,
        bundledAssetRelPaths: bundledAssetRelPaths,
        policy: policy,
      );
      expect(violations, isEmpty, reason: violations.join('\n'));
    });

    test('tool/ci scripts contain zero hardcoded machine-specific absolute paths', () {
      if (!(kModuleGateFlags['noHardcodedAbsolutePathsInToolCi'] ?? false)) {
        return;
      }
      final Directory toolCiDir = Directory(joinPath(repoRoot.path, 'tool/ci'));
      expect(toolCiDir.existsSync(), isTrue);
      final List<String> violations = <String>[];
      for (final File f in listFilesByExtensions(
        toolCiDir,
        const <String>{'.ps1', '.sh', '.dart', '.mjs'},
      )) {
        violations.addAll(
          checkNoHardcodedAbsolutePaths(
            relPath: relativePath(repoRoot, f),
            content: f.readAsStringSync(),
          ),
        );
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    });

    test('lib/ contains zero non-comment literal application version strings', () {
      if (!(kModuleGateFlags['noLiteralVersionInLibAndWeb'] ?? false)) return;
      final String versionName = parsePubspecVersionName(
        File(joinPath(repoRoot.path, 'pubspec.yaml')).readAsStringSync(),
      );
      final List<String> violations = <String>[];
      for (final File f in listFilesByExtensions(
        Directory(joinPath(repoRoot.path, 'lib')),
        const <String>{'.dart'},
      )) {
        violations.addAll(
          checkNoLiteralVersion(
            relPath: relativePath(repoRoot, f),
            content: f.readAsStringSync(),
            versionName: versionName,
          ),
        );
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    });
  });

  group('Gate 1 — Progressive M2..M8 Invariants (guarded by kModuleGateFlags)', () {
    test('M2..M8 toggled static rules pass when activated', () {
      final List<String> violations = <String>[];

      if (kModuleGateFlags['m2NoFakeCalibratedTelemetry'] ?? false) {
        final File engineFile = File(
          joinPath(repoRoot.path, 'lib/domain/algo/v2/periodiq_v2_engine.dart'),
        );
        violations.addAll(
          checkCalibrationTelemetryHonesty(engineFile.readAsStringSync()),
        );
      }

      if (kModuleGateFlags['m5StrictCspAndNoInlineScript'] ?? false) {
        final File indexFile =
            File(joinPath(repoRoot.path, 'web_frontend/index.html'));
        violations.addAll(
          checkIndexHtmlCspAndNoInlineScript(
            indexFile.readAsStringSync(),
            policy,
          ),
        );
      }

      if (kModuleGateFlags['m5OneShotBridgeTokenDelete'] ?? false) {
        final File bridgeFile =
            File(joinPath(repoRoot.path, 'web_frontend/js/core/bridge.js'));
        final Map<String, String> others = <String, String>{};
        for (final File f in listFilesByExtensions(
          Directory(joinPath(repoRoot.path, 'web_frontend/js')),
          const <String>{'.js'},
        )) {
          final String rel = relativePath(repoRoot, f);
          if (rel == 'web_frontend/js/core/bridge.js') continue;
          others[rel] = f.readAsStringSync();
        }
        violations.addAll(
          checkOneShotBridgeTokenContract(
            bridgeJs: bridgeFile.readAsStringSync(),
            otherJsFiles: others,
          ),
        );
      }

      if (kModuleGateFlags['m5NoLiteralVersionInTests'] ?? false) {
        final String versionName = parsePubspecVersionName(
          File(joinPath(repoRoot.path, 'pubspec.yaml')).readAsStringSync(),
        );
        for (final File f in listFilesByExtensions(
          Directory(joinPath(repoRoot.path, 'test')),
          const <String>{'.dart'},
        )) {
          violations.addAll(
            checkNoLiteralVersion(
              relPath: relativePath(repoRoot, f),
              content: f.readAsStringSync(),
              versionName: versionName,
            ),
          );
        }
      }

      if (kModuleGateFlags['m6DesktopCjkWeightClamp'] ?? false) {
        final Map<String, String> cssMap = <String, String>{};
        for (final File f in listFilesByExtensions(
          Directory(joinPath(repoRoot.path, 'web_frontend/css')),
          const <String>{'.css'},
        )) {
          cssMap[relativePath(repoRoot, f)] = f.readAsStringSync();
        }
        violations.addAll(checkDesktopCjkWeightClamp(cssMap));
      }

      if (kModuleGateFlags['m6CssNoEnglishContentLiterals'] ?? false) {
        for (final File f in listFilesByExtensions(
          Directory(joinPath(repoRoot.path, 'web_frontend/css')),
          const <String>{'.css'},
        )) {
          violations.addAll(
            checkCssNoEnglishContentLiterals(
              relPath: relativePath(repoRoot, f),
              cssSource: f.readAsStringSync(),
            ),
          );
        }
      }

      if (kModuleGateFlags['m7AndroidD2dXmlAndCleartext'] ?? false) {
        final File manifest = File(
          joinPath(repoRoot.path, 'android/app/src/main/AndroidManifest.xml'),
        );
        final File d2dXml = File(
          joinPath(
            repoRoot.path,
            'android/app/src/main/res/xml/data_extraction_rules.xml',
          ),
        );
        final File fullBackupXml = File(
          joinPath(
            repoRoot.path,
            'android/app/src/main/res/xml/full_backup_content.xml',
          ),
        );
        violations.addAll(
          checkAndroidManifestAndBackupXml(
            manifestXml: manifest.readAsStringSync(),
            dataExtractionRulesXml:
                d2dXml.existsSync() ? d2dXml.readAsStringSync() : null,
            fullBackupContentXml:
                fullBackupXml.existsSync() ? fullBackupXml.readAsStringSync() : null,
            policy: policy,
          ),
        );
      }

      if (kModuleGateFlags['m7AndroidScreenPrivacyHooks'] ?? false) {
        final File mainAct = File(
          joinPath(
            repoRoot.path,
            'android/app/src/main/kotlin/io/github/yui0818/periodiq/MainActivity.kt',
          ),
        );
        violations.addAll(
          checkAndroidScreenPrivacyHooks(mainAct.readAsStringSync(), policy),
        );
      }

      if (kModuleGateFlags['m7NoExternalSecureStoreDeleteAll'] ?? false) {
        for (final File f in listFilesByExtensions(
          Directory(joinPath(repoRoot.path, 'lib')),
          const <String>{'.dart'},
        )) {
          violations.addAll(
            checkNoExternalSecureStoreDeleteAll(
              relPath: relativePath(repoRoot, f),
              dartSource: f.readAsStringSync(),
            ),
          );
        }
      }

      if (kModuleGateFlags['m7PpgPrivacyDocSync'] ?? false) {
        final File privacy = File(joinPath(repoRoot.path, 'PRIVACY.md'));
        final File ppgKt = File(
          joinPath(
            repoRoot.path,
            'android/app/src/main/kotlin/io/github/yui0818/periodiq/PpgCameraHandler.kt',
          ),
        );
        violations.addAll(
          checkPpgPrivacyDisclosureSync(
            privacyMd: privacy.readAsStringSync(),
            ppgCameraHandlerKt: ppgKt.readAsStringSync(),
          ),
        );
      }

      expect(violations, isEmpty, reason: violations.join('\n'));
    });

    test('policy manifest defines all expected progressive rule flags', () {
      expect(kModuleGateFlags.containsKey('dependencyAllowlist'), isTrue);
      expect(kModuleGateFlags.containsKey('m2NoFakeCalibratedTelemetry'), isTrue);
      expect(kModuleGateFlags.containsKey('m5StrictCspAndNoInlineScript'), isTrue);
      expect(kModuleGateFlags.containsKey('m5OneShotBridgeTokenDelete'), isTrue);
      expect(kModuleGateFlags.containsKey('m6DesktopCjkWeightClamp'), isTrue);
      expect(kModuleGateFlags.containsKey('m6CssNoEnglishContentLiterals'), isTrue);
      expect(kModuleGateFlags.containsKey('m7AndroidD2dXmlAndCleartext'), isTrue);
      expect(kModuleGateFlags.containsKey('m7AndroidScreenPrivacyHooks'), isTrue);
      expect(
        kModuleGateFlags.containsKey('m7NoExternalSecureStoreDeleteAll'),
        isTrue,
      );
      expect(kModuleGateFlags.containsKey('m7PpgPrivacyDocSync'), isTrue);
    });
  });
}
