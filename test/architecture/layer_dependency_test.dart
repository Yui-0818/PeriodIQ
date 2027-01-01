// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'gate_rules.dart';

void main() {
  final repoRoot = Directory.current;
  final policy = GatePolicy.loadFromRepoRoot(repoRoot);

  group('PeriodIQ v4 Architecture & Privacy Gates', () {
    test('all Dart files under lib/ include PolyForm copyright header', () {
      final dartFiles = _listDartFiles(Directory(_join(repoRoot.path, 'lib')));
      expect(dartFiles, isNotEmpty);

      for (final file in dartFiles) {
        expect(
          hasPolyformHeader(file.readAsStringSync(), policy),
          isTrue,
          reason: '${_rel(repoRoot, file)} is missing PolyForm header in top ${policy.polyformScanTopLines} lines.',
        );
      }
    });

    test('four-layer unidirectional dependencies are strictly enforced', () {
      final libDir = Directory(_join(repoRoot.path, 'lib'));
      final dartFiles = _listDartFiles(libDir);
      expect(dartFiles, isNotEmpty);

      for (final file in dartFiles) {
        final relPath = _rel(repoRoot, file);
        final layer = _layerOf(relPath);
        final uris = _extractDirectiveUris(file.readAsStringSync());

        for (final rawUri in uris) {
          final target = _resolveUri(relPath, rawUri);

          switch (layer) {
            case 'core':
              expect(
                _isPureDartForbidden(rawUri),
                isFalse,
                reason: '$relPath (core) forbids UI/IO/FFI/Isolate import: $rawUri',
              );
              if (rawUri.startsWith('package:') &&
                  !rawUri.startsWith('package:periodiq/')) {
                fail(
                  '$relPath (core) forbids external package: $rawUri',
                );
              }
              if (target != null) {
                final targetLayer = _layerOf(target);
                expect(
                  const {'domain', 'data', 'platform', 'presentation', 'app'}
                      .contains(targetLayer),
                  isFalse,
                  reason: '$relPath (core) cannot depend on $targetLayer ($rawUri)',
                );
              }
            case 'domain':
              expect(
                _isPureDartForbidden(rawUri),
                isFalse,
                reason: '$relPath (domain) forbids Flutter/UI/IO import: $rawUri',
              );
              if (rawUri.startsWith('package:') &&
                  !rawUri.startsWith('package:periodiq/') &&
                  !_domainAllowedExternalPackages.contains(_packageName(rawUri))) {
                fail(
                  '$relPath (domain) forbids external/platform package: $rawUri',
                );
              }
              if (target != null) {
                final targetLayer = _layerOf(target);
                expect(
                  const {'core', 'domain'}.contains(targetLayer),
                  isTrue,
                  reason:
                      '$relPath (domain) can only import core/ or domain/, found $target ($rawUri)',
                );
              }
            case 'data':
              expect(
                _isFlutterUiToolkit(rawUri),
                isFalse,
                reason: '$relPath (data) forbids Flutter UI toolkit: $rawUri',
              );
              if (target != null) {
                final targetLayer = _layerOf(target);
                expect(
                  const {'presentation', 'app'}.contains(targetLayer),
                  isFalse,
                  reason: '$relPath (data) cannot depend on $targetLayer ($rawUri)',
                );
              }
            case 'platform':
              expect(
                _isPlatformImportAllowed(rawUri),
                isTrue,
                reason:
                    '$relPath (platform) forbids import $rawUri (only services.dart, foundation.dart, dart:ffi, package:ffi, dart:isolate, dart:io, and pure Dart/core/domain/platform are allowed)',
              );
              expect(
                _isFlutterUiToolkit(rawUri),
                isFalse,
                reason: '$relPath (platform) forbids Flutter UI toolkit: $rawUri',
              );
              if (target != null) {
                final targetLayer = _layerOf(target);
                expect(
                  const {'data', 'presentation', 'app'}.contains(targetLayer),
                  isFalse,
                  reason:
                      '$relPath (platform) cannot depend on $targetLayer ($rawUri)',
                );
              }
            case 'presentation':
              if (target != null) {
                final targetLayer = _layerOf(target);
                expect(
                  targetLayer == 'data',
                  isFalse,
                  reason:
                      '$relPath (presentation) must not directly import data/: $rawUri',
                );
              }
            case 'app':
              _assertHeadlessAppImportAllowed(relPath, rawUri, target);
            case 'bridge':
              _assertHeadlessBridgeImportAllowed(relPath, rawUri, target);
            case 'root':
              if (relPath == 'lib/main.dart') {
                _assertHeadlessBridgeImportAllowed(relPath, rawUri, target);
              }
          }
        }
      }
    });

    test(
      'lib/presentation is retired and lib/app, lib/bridge, lib/main.dart forbid widgets/dart:ui/presentation',
      () {
        expect(
          Directory(_join(repoRoot.path, 'lib/presentation')).existsSync(),
          isFalse,
          reason: 'Legacy lib/presentation/ must be deleted in Rev 2.0.',
        );

        final appDir = Directory(_join(repoRoot.path, 'lib/app'));
        final headlessFiles = _listDartFiles(appDir);
        expect(headlessFiles, isNotEmpty);

        for (final file in headlessFiles) {
          final relPath = _rel(repoRoot, file);
          final uris = _extractDirectiveUris(file.readAsStringSync());
          for (final rawUri in uris) {
            final target = _resolveUri(relPath, rawUri);
            _assertHeadlessAppImportAllowed(relPath, rawUri, target);
          }
        }

        final mainFile = File(_join(repoRoot.path, 'lib/main.dart'));
        expect(mainFile.existsSync(), isTrue);
        for (final rawUri in _extractDirectiveUris(mainFile.readAsStringSync())) {
          final target = _resolveUri('lib/main.dart', rawUri);
          _assertHeadlessBridgeImportAllowed('lib/main.dart', rawUri, target);
        }
      },
    );

    test(
      'lib/bridge forbids widgets/dart:ui/presentation, literal version, and local HTTP/socket listeners',
      () {
        final bridgeDir = Directory(_join(repoRoot.path, 'lib/bridge'));
        final bridgeFiles = _listDartFiles(bridgeDir);
        expect(bridgeFiles, isNotEmpty);

        final pubspec = File(_join(repoRoot.path, 'pubspec.yaml'));
        expect(pubspec.existsSync(), isTrue);
        final versionName = _parsePubspecVersionName(pubspec.readAsStringSync());
        expect(versionName, isNotEmpty);

        final forbiddenServerPattern = RegExp(
          '\\b(${policy.forbiddenServerSymbols.join('|')})\\b',
        );

        for (final file in bridgeFiles) {
          final relPath = _rel(repoRoot, file);
          final content = file.readAsStringSync();
          final uris = _extractDirectiveUris(content);
          for (final rawUri in uris) {
            final target = _resolveUri(relPath, rawUri);
            _assertHeadlessBridgeImportAllowed(relPath, rawUri, target);
          }
          final versionViolations = checkNoLiteralVersion(
            relPath: relPath,
            content: content,
            versionName: versionName,
          );
          expect(
            versionViolations,
            isEmpty,
            reason: versionViolations.join('\n'),
          );
          final serverMatch = forbiddenServerPattern.firstMatch(content);
          if (serverMatch != null) {
            fail(
              '$relPath contains forbidden local server symbol "${serverMatch.group(0)}"',
            );
          }
        }
      },
    );

    test(
      'lib/app never imports material.dart or cupertino.dart',
      () {
        for (final folder in const ['lib/app']) {
          final dir = Directory(_join(repoRoot.path, folder));
          if (!dir.existsSync()) continue;
          for (final file in _listDartFiles(dir)) {
            final relPath = _rel(repoRoot, file);
            final uris = _extractDirectiveUris(file.readAsStringSync());
            for (final rawUri in uris) {
              if (_isFlutterUiToolkit(rawUri) &&
                  rawUri != 'package:flutter/widgets.dart') {
                fail(
                  '$relPath must not import Material/Cupertino UI kit: $rawUri',
                );
              }
            }
          }
        }
      },
    );

    test('lib/app contains zero literal version strings', () {
      final pubspec = File(_join(repoRoot.path, 'pubspec.yaml'));
      expect(pubspec.existsSync(), isTrue);
      final versionName = _parsePubspecVersionName(pubspec.readAsStringSync());
      expect(versionName, isNotEmpty);

      for (final folder in const ['lib/app']) {
        final dir = Directory(_join(repoRoot.path, folder));
        if (!dir.existsSync()) continue;
        for (final file in _listDartFiles(dir)) {
          final content = file.readAsStringSync();
          expect(
            content.contains(versionName),
            isFalse,
            reason:
                '${_rel(repoRoot, file)} contains hardcoded version "$versionName"',
          );
        }
      }
    });

    test('boundary READMEs exist with <= 15 lines and no extra READMEs exist', () {
      const requiredReadmes = <String>{
        'lib/README.md',
        'lib/domain/README.md',
        'lib/data/README.md',
        'lib/platform/README.md',
      };

      for (final relPath in requiredReadmes) {
        final file = File(_join(repoRoot.path, relPath));
        expect(file.existsSync(), isTrue, reason: 'Missing required $relPath');
        final lineCount = file.readAsLinesSync().length;
        expect(
          lineCount,
          lessThanOrEqualTo(15),
          reason: '$relPath has $lineCount lines (limit is 15)',
        );
      }

      final libDir = Directory(_join(repoRoot.path, 'lib'));
      final foundReadmes = libDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((File f) => _basename(f.path).toLowerCase() == 'readme.md')
          .map((File f) => _rel(repoRoot, f))
          .toSet();

      expect(
        foundReadmes,
        equals(requiredReadmes),
        reason:
            'Unexpected README.md files under lib/ (forbidden in core/, app/, or depth >= 2)',
      );
    });

    test('pubspec.yaml and pubspec.lock match exact privacy_gate_policy.json allowlist', () {
      final pubspecFile = File(_join(repoRoot.path, 'pubspec.yaml'));
      final lockFile = File(_join(repoRoot.path, 'pubspec.lock'));
      expect(pubspecFile.existsSync(), isTrue);
      expect(lockFile.existsSync(), isTrue);

      final violations = checkDependencyAllowlist(
        pubspecYaml: pubspecFile.readAsStringSync(),
        pubspecLock: lockFile.readAsStringSync(),
        policy: policy,
      );
      expect(violations, isEmpty, reason: violations.join('\n'));
    });

    test(
      'lib/domain contains zero forbidden legacy fertility or safe-period terms',
      () {
        final domainDir = Directory(_join(_join(repoRoot.path, 'lib'), 'domain'));
        final dartFiles = _listDartFiles(domainDir);
        expect(dartFiles, isNotEmpty);

        final forbiddenPattern = RegExp(
          r'(fertile|fertility|safePeriod|safe_period|安全期|易孕期)',
          caseSensitive: false,
        );

        for (final file in dartFiles) {
          final content = file.readAsStringSync();
          final match = forbiddenPattern.firstMatch(content);
          if (match != null) {
            fail(
              '${_rel(repoRoot, file)} contains forbidden term "${match.group(0)}"',
            );
          }
        }
      },
    );
  });

  group('PeriodIQ v4 Unified web_frontend Static Privacy & Contract Gates', () {
    final webDir = Directory(_join(repoRoot.path, 'web_frontend'));

    List<File> listWebTextFiles() {
      if (!webDir.existsSync()) return const <File>[];
      return webDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((File f) =>
              f.path.endsWith('.js') ||
              f.path.endsWith('.css') ||
              f.path.endsWith('.html'))
          .toList()
        ..sort((File a, File b) => a.path.compareTo(b.path));
    }

    test('zero remote URLs, mock files, browser storage, hardcoded versions, or banned assets in web_frontend/', () {
      expect(webDir.existsSync(), isTrue);

      final pubspecFile = File(_join(repoRoot.path, 'pubspec.yaml'));
      final versionName = _parsePubspecVersionName(pubspecFile.readAsStringSync());
      expect(versionName, isNotEmpty);

      final allFiles = webDir.listSync(recursive: true).whereType<File>().toList();
      final fileViolations = checkForbiddenFileNames(
        relPaths: allFiles.map((File f) => _rel(repoRoot, f)),
        policy: policy,
      );
      expect(fileViolations, isEmpty, reason: fileViolations.join('\n'));
      for (final file in allFiles) {
        final name = _basename(file.path).toLowerCase();
        expect(name.contains('notosanssc'), isFalse,
            reason: 'Forbidden NotoSansSC asset: ${_rel(repoRoot, file)}');
      }

      final textFiles = listWebTextFiles();
      expect(textFiles, isNotEmpty);

      for (final file in textFiles) {
        final relPath = _rel(repoRoot, file);
        final raw = file.readAsStringSync();
        final webViolations = checkWebForbiddenContent(
          relPath: relPath,
          rawContent: raw,
          policy: policy,
        );
        expect(webViolations, isEmpty, reason: webViolations.join('\n'));
        final versionViolations = checkNoLiteralVersion(
          relPath: relPath,
          content: raw,
          versionName: versionName,
        );
        expect(versionViolations, isEmpty, reason: versionViolations.join('\n'));
      }
    });

    test('index.html and base.css enforce offline favicon, boot prefs, and grain tokens', () {
      final indexHtml = File(_join(webDir.path, 'index.html')).readAsStringSync();
      expect(indexHtml, contains('data:image/svg+xml'));
      expect(indexHtml, contains('window.__piqBootPrefs'));

      final baseCss = File(_join(_join(webDir.path, 'css'), 'base.css')).readAsStringSync();
      expect(baseCss, contains('--grain'));
    });

    test('all 62 BridgeDispatcher methods and 5 host events are wired under web_frontend/js/', () {
      final dispatcherFile = File(_join(repoRoot.path, 'lib/bridge/bridge_dispatcher.dart'));
      expect(dispatcherFile.existsSync(), isTrue);
      final dispatcherSrc = dispatcherFile.readAsStringSync();

      final expectedMethods = RegExp(r"'([a-z]+\.[a-zA-Z]+)'\s*=>")
          .allMatches(dispatcherSrc)
          .map((Match m) => m.group(1)!)
          .toSet();
      expect(expectedMethods.length, greaterThanOrEqualTo(62),
          reason: 'Expected >= 62 BridgeDispatcher methods');

      final jsFiles = _listWebJsFiles(Directory(_join(webDir.path, 'js')));
      expect(jsFiles, isNotEmpty);
      final allJs = jsFiles.map((File f) => f.readAsStringSync()).join('\n');

      // Explicit allowlist of routes not yet wired in web_frontend/js/.
      const pendingOrBackendOnlyRoutes = <String>{
        'backup.restoreSnapshot', // Permanent backend-only passphrase-verified recovery RPC per BKR-011 / Council D5.2
      };

      for (final method in expectedMethods) {
        if (pendingOrBackendOnlyRoutes.contains(method)) {
          continue;
        }
        expect(
          allJs.contains("'$method'") || allJs.contains('"$method"'),
          isTrue,
          reason: 'Bridge method "$method" is not wired in web_frontend/js/',
        );
      }

      expect(allJs.contains("'vault:locked'") || allJs.contains('"vault:locked"'), isTrue,
          reason: 'Host event vault:locked is not subscribed under web_frontend/js/');
      expect(
          allJs.contains("'window:maximizedChanged'") ||
              allJs.contains('"window:maximizedChanged"'),
          isTrue,
          reason: 'Host event window:maximizedChanged is not subscribed under web_frontend/js/');
      expect(allJs, contains('isMaximized'),
          reason: 'window:maximizedChanged payload field isMaximized missing under web_frontend/js/');
      for (final ev in const <String>['ppg:sample', 'ppg:result', 'ppg:error']) {
        expect(
          allJs.contains("'$ev'") || allJs.contains('"$ev"'),
          isTrue,
          reason: 'Host event $ev is not subscribed under web_frontend/js/',
        );
      }
    });

    test('U3: #pg-hist has no duplicate today-journal or backfill-period action buttons', () {
      final html = File(_join(webDir.path, 'index.html')).readAsStringSync();
      final start = html.indexOf('<section class="page" id="pg-hist">');
      expect(start, isNot(-1));
      final end = html.indexOf('</section>', start);
      expect(end, greaterThan(start));
      final histHtml = html.substring(start, end);

      final historyJs =
          File(_join(_join(_join(webDir.path, 'js'), 'pages'), 'history.js'))
              .readAsStringSync();

      final duplicateHistActions = RegExp(
        r'(pg-journal|journal\.|backfill|补录经期|补录|查看今日日记|today.?journal)',
        caseSensitive: false,
      );
      expect(duplicateHistActions.hasMatch(histHtml), isFalse,
          reason: '#pg-hist in index.html must not add duplicate journal/backfill buttons');
      expect(duplicateHistActions.hasMatch(historyJs), isFalse,
          reason: 'history.js must not add duplicate journal/backfill buttons');
    });

    test('app.js nav() initializes finish and fallback timer before guarded startAnims()', () {
      final appJs =
          File(_join(_join(_join(webDir.path, 'js'), 'core'), 'app.js'))
              .readAsStringSync();
      final navStart = appJs.indexOf('const nav = function nav');
      expect(navStart, isNot(-1), reason: 'nav() not found in app.js');
      final navEnd = appJs.indexOf('const wave =', navStart);
      expect(navEnd, greaterThan(navStart),
          reason: 'Could not bound nav() in app.js');

      final navBody = appJs.substring(navStart, navEnd);
      final finishIdx = navBody.indexOf('const finish =');
      final tmIdx = navBody.indexOf('tm = setTimeout(finish');
      final transIdx = navBody.indexOf('trans = { finish };');
      final startAnimsCallIdx = navBody.indexOf('startAnims()');
      final guardedStartPattern = RegExp(
        r'try\s*\{\s*startAnims\(\);\s*\}\s*catch\s*\([^)]*\)\s*\{\s*finish\(\);\s*\}',
      );
      final guardedMatch = guardedStartPattern.firstMatch(navBody);

      expect(finishIdx, greaterThan(-1),
          reason: 'nav() must define const finish =');
      expect(tmIdx, greaterThan(-1),
          reason: 'nav() must register tm = setTimeout(finish, ...)');
      expect(transIdx, greaterThan(-1),
          reason: 'nav() must register trans = { finish };');
      expect(startAnimsCallIdx, greaterThan(-1),
          reason: 'nav() must invoke startAnims()');
      expect(guardedMatch, isNotNull,
          reason:
              'nav() must guard startAnims() with try { startAnims(); } catch (_) { finish(); }');
      expect(finishIdx, lessThan(startAnimsCallIdx),
          reason:
              'const finish = must appear strictly before startAnims() is called (TDZ prevention)');
      expect(tmIdx, lessThan(startAnimsCallIdx),
          reason:
              'tm = setTimeout(finish, ...) must appear before startAnims() is called');
      expect(transIdx, lessThan(startAnimsCallIdx),
          reason:
              'trans = { finish }; must be registered before startAnims() is called');
      expect(startAnimsCallIdx, greaterThanOrEqualTo(guardedMatch!.start),
          reason: 'First startAnims() call must be inside try/catch guard');
    });

    test('Commit 2 polish guards: Insights unified meridian funnel, Data zero format-guide, You zero slow entry fades', () {
      final insightsCssFile =
          File(_join(_join(webDir.path, 'css'), 'insights.css'));
      final insightsCss = insightsCssFile.readAsStringSync();
      expect(insightsCssFile.lengthSync(), lessThanOrEqualTo(64000),
          reason: 'insights.css must stay <= 64,000 bytes (flat universal CSS)');
      expect(insightsCss.contains('.x-fc-s+.x-fc-s'), isFalse,
          reason: 'Broken adjacent-sibling .x-fc-s+.x-fc-s must not reappear');
      expect(insightsCss.contains('.x-fc-s + .x-fc-s'), isFalse,
          reason: 'Broken adjacent-sibling .x-fc-s + .x-fc-s must not reappear');
      final sharedBlockStart = insightsCss.indexOf('#pg-ins{');
      final mobileBlockStart =
          insightsCss.indexOf('body:not(.piq-shell) #pg-ins');
      final desktopBlockStart =
          insightsCss.indexOf('body.piq-shell #pg-ins');
      expect(sharedBlockStart, greaterThan(-1),
          reason: 'Shared Insights block missing');
      expect(mobileBlockStart, greaterThan(sharedBlockStart),
          reason: 'Mobile Insights rules missing');
      expect(desktopBlockStart, greaterThan(mobileBlockStart),
          reason: 'Desktop Insights rules missing');
      final sharedBlock =
          insightsCss.substring(sharedBlockStart, mobileBlockStart);
      expect(sharedBlock.contains('.x-fc-meridian'), isTrue,
          reason: '.x-fc-meridian must be unified across desktop & mobile');
      expect(sharedBlock.contains('.x-fc-zero'), isTrue,
          reason: '.x-fc-zero must be unified across desktop & mobile');
      for (final dead in <String>['.x-fc-art', '.x-fc-ring', '.x-fc-errs', '.x-fc-err']) {
        expect(insightsCss.contains(dead), isFalse,
            reason: 'Dead scatter rule $dead must stay removed from insights.css');
      }

      final youTransferJs = File(
              _join(_join(_join(webDir.path, 'js'), 'pages'), 'you.transfer.js'))
          .readAsStringSync();
      final youDataCss =
          File(_join(_join(webDir.path, 'css'), 'you.data.css'))
              .readAsStringSync();
      for (final token in <String>['tra.guideBtn', 'x-fmt-go', 'x-fmt-pane']) {
        expect(youTransferJs.contains(token), isFalse,
            reason: 'you.transfer.js must not reintroduce $token');
        expect(youDataCss.contains(token), isFalse,
            reason: 'you.data.css must not reintroduce $token');
      }
      for (final locale in <String>['zh-CN.js', 'en.js', 'es.js']) {
        final src = File(_join(_join(_join(webDir.path, 'js'), 'i18n'), locale))
            .readAsStringSync();
        expect(src.contains("'tra.guideBtn'"), isFalse,
            reason: '$locale must not contain removed tra.guideBtn');
        expect(src.contains('"tra.guideBtn"'), isFalse,
            reason: '$locale must not contain removed tra.guideBtn');
      }

      final youCss = File(_join(_join(webDir.path, 'css'), 'you.css'))
          .readAsStringSync();
      for (final kf in <String>[
        '@keyframes x-ignite',
        '@keyframes x-fade',
        '@keyframes x-rise',
        '@keyframes x-seat',
      ]) {
        expect(youCss.contains(kf), isFalse,
            reason: 'you.css must not reintroduce orphaned $kf entry fade');
      }
    });

    test('Target 1 anti-regression guards: expand window, compositor-only disclosure, You glass continuity, zero-rect glass guards', () {
      final perfJs = File(
              _join(_join(_join(webDir.path, 'js'), 'core'), 'perf.js'))
          .readAsStringSync();
      expect(perfJs.contains('beginExpand'), isTrue,
          reason: 'perf.js must define beginExpand');
      expect(perfJs.contains('isExpanding'), isTrue,
          reason: 'perf.js must define isExpanding');

      final motionJs = File(
              _join(_join(_join(webDir.path, 'js'), 'core'), 'motion.js'))
          .readAsStringSync();
      final discStart = motionJs.indexOf('const disclosure =');
      expect(discStart, greaterThan(-1),
          reason: 'disclosure() missing in motion.js');
      final discEnd = motionJs.indexOf('const modal =', discStart);
      expect(discEnd, greaterThan(discStart),
          reason: 'Could not bound disclosure() in motion.js');
      final discBody = motionJs.substring(discStart, discEnd);
      for (final prop in <String>[
        'marginTop:',
        'paddingTop:',
        'borderTopWidth:',
      ]) {
        expect(discBody.contains(prop), isFalse,
            reason: 'motion.js disclosure() must not animate layout property $prop');
      }
      expect(discBody.contains('clipPath'), isTrue,
          reason: 'motion.js disclosure() must use clipPath');

      final youCss = File(_join(_join(webDir.path, 'css'), 'you.css'))
          .readAsStringSync();
      expect(
        RegExp(r'stage\.morphing\s+\.sat[^}]*backdrop-filter\s*:\s*none')
            .hasMatch(youCss),
        isFalse,
        reason: 'you.css must not disable backdrop-filter during stage.morphing',
      );

      for (final pageFile in <String>[
        'history.js',
        'calendar.js',
        'today.js',
        'insights.js',
      ]) {
        final src = File(
                _join(_join(_join(webDir.path, 'js'), 'pages'), pageFile))
            .readAsStringSync();
        expect(
          RegExp(r'\.width\s*<\s*2').hasMatch(src) &&
              RegExp(r'\.height\s*<\s*2').hasMatch(src),
          isTrue,
          reason:
              '$pageFile must guard glassRects against zero-size rects (width < 2 || height < 2)',
        );
      }
    });

    test('Mobile silky motion & You liquid morph static guardrails', () {
      final motionJs = File(
              _join(_join(_join(webDir.path, 'js'), 'core'), 'motion.js'))
          .readAsStringSync();
      for (final curve in <String>[
        'MOB_EASE_OPEN_LIGHT',
        'MOB_EASE_OPEN_CARD',
        'MOB_EASE_CLOSE',
      ]) {
        expect(motionJs.contains(curve), isTrue,
            reason: 'motion.js must define and export $curve');
      }
      final discStart = motionJs.indexOf('const disclosure =');
      final discEnd = motionJs.indexOf('const modal =', discStart);
      final discBody = motionJs.substring(discStart, discEnd);
      for (final prop in <String>[
        'marginTop:',
        'marginBottom:',
        'paddingTop:',
        'paddingBottom:',
        'borderTopWidth:',
        'height:',
        'maxHeight:',
      ]) {
        expect(discBody.contains(prop), isFalse,
            reason: 'motion.js disclosure() must not animate layout property $prop');
      }

      final youJs = File(
              _join(_join(_join(webDir.path, 'js'), 'pages'), 'you.js'))
          .readAsStringSync();
      expect(youJs.contains('function enterChamberBox('), isTrue,
          reason: 'you.js must define 1B++ enterChamberBox() fixed-chamber morph');
      expect(youJs.contains('function runMobMorph('), isTrue,
          reason: 'you.js must drive mobile morph via compositor WAAPI runMobMorph()');
      expect(youJs.contains('st.clipPath = cpS'), isFalse,
          reason: 'you.js must not animate per-frame clipPath on mobile (prevents +357 SharedImage churn)');
      expect(youJs.contains('function pulseAt('), isTrue,
          reason: 'you.js must preserve gravitational pulseAt() recoil');
      expect(youJs.contains('MOB_MORPH_CADENCE_MS'), isFalse,
          reason: 'you.js must not reintroduce 32ms mobile morph cadence throttling (V4-D12)');
      expect(youJs.contains('mobCadence'), isFalse,
          reason: 'you.js must not reintroduce 32ms mobile sky/av cadence throttling (V4-D12)');
      expect(youJs.contains('dockBox'), isFalse,
          reason: 'you.js must not reintroduce legacy stadium dockBox flipping');
      final youCss = File(_join(_join(webDir.path, 'css'), 'you.css'))
          .readAsStringSync();
      expect(
        youJs.contains('* 170 - s.vx * 16') &&
            youCss.contains('cubic-bezier(.22,.72,.24,1)'),
        isTrue,
        reason:
            'you.js must drive continuous spring (k=170, c=16) and you.css must use smooth symmetric close curve',
      );
      expect(youJs.contains('.34,.08,.24,1'), isFalse,
          reason: 'you.js must not use abrupt .34,.08,.24,1 close curve');
      final drawSkyStart = youJs.indexOf('if (skyOnce || !dlgOpen)');
      expect(drawSkyStart, greaterThan(-1),
          reason: 'full-rAF drawSky block missing in you.js');
      final drawSkyEnd = youJs.indexOf('requestAnimationFrame(loop);', drawSkyStart);
      expect(drawSkyEnd, greaterThan(drawSkyStart),
          reason: 'Could not bound drawSky block in you.js');
      final drawSkyBody = youJs.substring(drawSkyStart, drawSkyEnd);
      expect(drawSkyBody.contains('state.scene.drawSky(t);'), isTrue,
          reason: 'you.js must invoke state.scene.drawSky(t) at full rAF without cadence throttling');

      final calGridJs = File(
              _join(_join(_join(webDir.path, 'js'), 'pages'), 'calendar.grid.js'))
          .readAsStringSync();
      final jumpStart = calGridJs.indexOf('function jump(v)');
      expect(jumpStart, greaterThan(-1),
          reason: 'jump(v) missing in calendar.grid.js');
      final jumpElseStart = calGridJs.indexOf('} else {', jumpStart);
      expect(jumpElseStart, greaterThan(jumpStart),
          reason: 'jump(v) backward branch missing in calendar.grid.js');
      final jumpEnd = calGridJs.indexOf('setMonthTitle(', jumpElseStart);
      expect(jumpEnd, greaterThan(jumpElseStart),
          reason:
              'Could not bound jump(v) backward branch in calendar.grid.js');
      final jumpBackBody = calGridJs.substring(jumpElseStart, jumpEnd);
      expect(jumpBackBody.contains('build(state.view)'), isTrue,
          reason:
              'calendar.grid.js jump(v) backward branch must use build(state.view)');
      expect(
        calGridJs.contains('[build(shift(state.view, -1)), state.L3[1], old]'),
        isFalse,
        reason:
            'calendar.grid.js jump(v) must not reuse stale L3[1] as middle layer',
      );

      expect(
        RegExp(r'\.sat[^}]*backdrop-filter\s*:\s*none').hasMatch(youCss),
        isFalse,
        reason: 'you.css must never set backdrop-filter: none on .sat',
      );
    });

    test('K60 3-bug anti-regression guards: hist enter sync, vertical label, insights dots/focus/backtest sign', () {
      final baseCss = File(_join(_join(webDir.path, 'css'), 'base.css'))
          .readAsStringSync();
      expect(
        baseCss.contains(
            '.page.entering .pgi{will-change:transform;transform-origin:50% calc(50dvh - var(--shell-h,0px) * .5)}'),
        isTrue,
        reason:
            'base.css must anchor .page.entering .pgi transform-origin to viewport center minus half --shell-h',
      );

      final appJs = File(_join(_join(_join(webDir.path, 'js'), 'core'), 'app.js'))
          .readAsStringSync();
      final prepIdx = appJs.indexOf('inn.api.prepareEnter');
      final startAnimsDeclIdx = appJs.indexOf('const startAnims = () => {');
      expect(prepIdx, greaterThan(-1),
          reason: 'app.js nav() must invoke optional inn.api.prepareEnter()');
      expect(prepIdx, lessThan(startAnimsDeclIdx),
          reason:
              'app.js nav() must invoke prepareEnter() strictly before startAnims()');

      final historyJs = File(
              _join(_join(_join(webDir.path, 'js'), 'pages'), 'history.js'))
          .readAsStringSync();
      expect(historyJs.contains('function prepareEnter()'), isTrue,
          reason: 'history.js must define prepareEnter()');
      expect(historyJs.contains('function parseEnterMatrix('), isTrue,
          reason: 'history.js must define zero-alloc parseEnterMatrix()');
      expect(historyJs.contains('cpDocRect(') && historyJs.contains('docTop'), isTrue,
          reason: 'history.js must store document-space docTop coordinates in syncRects()');
      expect(
        historyJs.contains(
            'if (!entering && (rectDirty || (!activeTransitions.size && now < rectUntil && now - lastRectSync >= 0.11))) {'),
        isTrue,
        reason: 'history.js must skip syncRects() while entering transition runs and honor activeTransitions',
      );
      expect(historyJs.contains('drawRuler(t, enterM);'), isTrue,
          reason: 'history.js must pass enterM matrix into drawRuler()');

      final historyCss = File(_join(_join(webDir.path, 'css'), 'history.css'))
          .readAsStringSync();
      final clMatch =
          RegExp(r'#pg-hist\s+\.cl\s*\{([^}]*)\}').firstMatch(historyCss);
      expect(clMatch, isNotNull, reason: '#pg-hist .cl rule missing');
      final clRule = clMatch!.group(1)!;
      expect(clRule.contains('writing-mode:vertical-rl'), isTrue,
          reason: '#pg-hist .cl must keep writing-mode:vertical-rl');
      expect(clRule.contains('rotate:180deg'), isFalse,
          reason: '#pg-hist .cl must not invert vertical CJK text with rotate:180deg');

      final insightsCss = File(_join(_join(webDir.path, 'css'), 'insights.css'))
          .readAsStringSync();
      expect(
        insightsCss.contains(
            ':is(b,span,em)[data-fc]:not([data-fc=dots]):empty::before'),
        isTrue,
        reason: 'insights.css must exclude [data-fc=dots] from empty dash pseudo-element',
      );
      expect(
        RegExp(r'\.x-fc-h:is\([^)]*(?<![a-z-]):focus(?![a-z-])')
            .hasMatch(insightsCss),
        isFalse,
        reason:
            'insights.css must not bind sticky touch :focus on .x-fc-h (use :focus-visible,:active)',
      );

      final hydrateJs = File(
              _join(_join(_join(webDir.path, 'js'), 'core'), 'hydrate.js'))
          .readAsStringSync();
      expect(hydrateJs.contains('backtest: Array.isArray(an.data.backtest)'),
          isTrue,
          reason: 'hydrate.js must forward snapshot.backtest');

      final insightsJs = File(
              _join(_join(_join(webDir.path, 'js'), 'pages'), 'insights.js'))
          .readAsStringSync();
      expect(insightsJs.contains('Array.isArray(snap.backtest)'), isTrue,
          reason: 'insights.js must prefer snap.backtest single source');
      expect(insightsJs.contains('errors.push(an - pn)'), isTrue,
          reason: 'insights.js persisted fallback must use actual - predicted (an - pn)');
      expect(insightsJs.contains('errors.push(starts[i] - pred)'), isFalse,
          reason: 'WCB-011: insights.js must not fabricate local rolling-mean backtest errors');
      expect(insightsJs.contains('errors.push(pn - an)'), isFalse,
          reason: 'insights.js must not use inverted sign pn - an');
      expect(insightsJs.contains('errors.push(pred - starts[i])'), isFalse,
          reason: 'insights.js must not use inverted sign pred - starts[i]');
      expect(insightsJs.contains('filter(x => x >= 7 && x <= 90)'), isFalse,
          reason: 'WCB-011: dead local rolling-mean backtest replay must remain removed from insights.js');
    });

    _registerCssCompatibilityGate(webDir);
  });
}

List<File> _listWebJsFiles(Directory dir) {
  if (!dir.existsSync()) return const <File>[];
  return dir
      .listSync(recursive: true)
      .whereType<File>()
      .where((File f) => f.path.endsWith('.js'))
      .toList()
    ..sort((File a, File b) => a.path.compareTo(b.path));
}

const Set<String> _domainAllowedExternalPackages = <String>{
  'meta',
  'collection',
};

bool _isPureDartForbidden(String uri) {
  return uri.startsWith('package:flutter/') ||
      uri.startsWith('package:material_ui/') ||
      uri.startsWith('package:cupertino_ui/') ||
      uri == 'dart:ui' ||
      uri == 'dart:io' ||
      uri == 'dart:ffi' ||
      uri == 'dart:isolate' ||
      uri == 'dart:html' ||
      uri == 'dart:js' ||
      uri == 'dart:js_interop';
}

bool _isPlatformImportAllowed(String uri) {
  if (uri.startsWith('package:flutter/')) {
    return const <String>{
      'package:flutter/services.dart',
      'package:flutter/foundation.dart',
    }.contains(uri);
  }
  if (uri.startsWith('package:')) {
    return uri.startsWith('package:periodiq/') ||
        uri.startsWith('package:ffi/');
  }
  if (uri.startsWith('dart:')) {
    return uri != 'dart:ui' &&
        uri != 'dart:html' &&
        uri != 'dart:js' &&
        uri != 'dart:js_interop';
  }
  return true;
}

bool _isFlutterUiToolkit(String uri) {
  return uri == 'package:flutter/material.dart' ||
      uri == 'package:flutter/widgets.dart' ||
      uri == 'package:flutter/cupertino.dart' ||
      uri.startsWith('package:material_ui/') ||
      uri.startsWith('package:cupertino_ui/');
}

void _assertHeadlessAppImportAllowed(
  String relPath,
  String rawUri,
  String? target,
) {
  expect(
    _isFlutterUiToolkit(rawUri) || rawUri == 'dart:ui',
    isFalse,
    reason:
        '$relPath (headless app) forbids Flutter UI / dart:ui import: $rawUri',
  );
  if (target != null) {
    expect(
      _layerOf(target) == 'presentation',
      isFalse,
      reason:
          '$relPath (headless app) must not depend on presentation/: $rawUri',
    );
  }
}

void _assertHeadlessBridgeImportAllowed(
  String relPath,
  String rawUri,
  String? target,
) {
  expect(
    _isFlutterUiToolkit(rawUri) ||
        rawUri == 'dart:ui' ||
        rawUri == 'dart:html' ||
        rawUri == 'dart:js' ||
        rawUri == 'dart:js_interop',
    isFalse,
    reason: '$relPath (bridge) forbids Flutter UI / dart:ui / web import: $rawUri',
  );
  if (target != null) {
    expect(
      _layerOf(target) == 'presentation',
      isFalse,
      reason: '$relPath (bridge) must not depend on presentation/: $rawUri',
    );
  }
}

void _registerCssCompatibilityGate(Directory webDir) {
  test('All web_frontend/css/*.css forbid native CSS Nesting & unbalanced syntax', () {
    final cssDir = Directory(_join(webDir.path, 'css'));
    expect(cssDir.existsSync(), isTrue, reason: 'web_frontend/css/ missing');
    final cssFiles = cssDir
        .listSync()
        .whereType<File>()
        .where((File f) => f.path.endsWith('.css'))
        .toList()
      ..sort((File a, File b) => a.path.compareTo(b.path));
    expect(cssFiles, isNotEmpty);

    for (final file in cssFiles) {
      final name = _basename(file.path);
      final src = file.readAsStringSync();
      final stack = <({bool isGroup, bool isKf, String hdr})>[];
      final buf = StringBuffer();
      var inComment = false;
      String? quote;
      var parenDepth = 0;
      var trueNested = 0;
      var nestedAtRules = 0;
      final sampleNested = <String>[];

      for (var i = 0; i < src.length; i++) {
        final c = src[i];
        final n = i + 1 < src.length ? src[i + 1] : '';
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
          expect(parenDepth, greaterThanOrEqualTo(0),
              reason: '$name has unmatched closing parenthesis at offset $i');
        }
        if (parenDepth == 0 && c == '{') {
          final raw = buf.toString();
          final semiIdx = raw.lastIndexOf(';');
          final hdr = (semiIdx >= 0 ? raw.substring(semiIdx + 1) : raw).trim();
          if (stack.isNotEmpty) {
            final top = stack.last;
            if (!top.isGroup && !top.isKf) {
              if (hdr.startsWith('@')) {
                nestedAtRules++;
              } else {
                trueNested++;
              }
              if (sampleNested.length < 5) sampleNested.add(hdr);
            }
          }
          final lower = hdr.toLowerCase();
          final isKf = lower.startsWith('@keyframes ') ||
              lower.startsWith('@-webkit-keyframes ');
          final isGroup = lower.startsWith('@media') ||
              lower.startsWith('@supports') ||
              lower.startsWith('@container') ||
              lower.startsWith('@layer') ||
              lower.startsWith('@scope') ||
              lower.startsWith('@starting-style');
          stack.add((isGroup: isGroup, isKf: isKf, hdr: hdr));
          buf.clear();
        } else if (parenDepth == 0 && c == '}') {
          expect(stack, isNotEmpty,
              reason: '$name has unmatched closing brace at offset $i');
          stack.removeLast();
          buf.clear();
        } else if (parenDepth == 0 && c == ';') {
          buf.clear();
        } else {
          buf.write(c);
        }
      }

      expect(inComment, isFalse, reason: '$name has an unclosed /* comment');
      expect(quote, isNull, reason: '$name has an unclosed string literal');
      expect(parenDepth, equals(0), reason: '$name has unclosed "("');
      expect(stack, isEmpty, reason: '$name has unclosed "{"');
      expect(
        trueNested,
        equals(0),
        reason:
            '$name must not use native CSS style-rule nesting (breaks WebView <120). Samples: $sampleNested',
      );
      expect(
        nestedAtRules,
        equals(0),
        reason:
            '$name must not nest @media/@supports/@container inside style rules (breaks WebView <112). Samples: $sampleNested',
      );
    }
  });
}

String _packageName(String packageUri) {
  final withoutScheme = packageUri.substring('package:'.length);
  final slashIndex = withoutScheme.indexOf('/');
  return slashIndex == -1
      ? withoutScheme
      : withoutScheme.substring(0, slashIndex);
}

String _layerOf(String relPath) {
  final parts = relPath.split('/');
  if (parts.length < 2 || parts[0] != 'lib') return 'other';
  if (parts.length == 2) return 'root';
  return parts[1];
}

String? _resolveUri(String sourceRelPath, String rawUri) {
  if (rawUri.startsWith('dart:')) return null;
  if (rawUri.startsWith('package:periodiq/')) {
    return 'lib/${rawUri.substring('package:periodiq/'.length)}';
  }
  if (rawUri.startsWith('package:')) return null;

  final sourceDir = _dirname(sourceRelPath);
  final resolved = Uri.parse('$sourceDir/').resolve(rawUri).path;
  return resolved.startsWith('/') ? resolved.substring(1) : resolved;
}

List<String> _extractDirectiveUris(String source) =>
    extractDirectiveUris(source);

String _parsePubspecVersionName(String content) =>
    parsePubspecVersionName(content);

List<File> _listDartFiles(Directory dir) {
  if (!dir.existsSync()) return const <File>[];
  return dir
      .listSync(recursive: true)
      .whereType<File>()
      .where((File f) => f.path.endsWith('.dart'))
      .toList()
    ..sort((File a, File b) => a.path.compareTo(b.path));
}

String _join(String base, String child) {
  final normalizedBase = base.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
  final normalizedChild = child.replaceAll('\\', '/').replaceAll(RegExp(r'^/+'), '');
  return '$normalizedBase/$normalizedChild';
}

String _rel(Directory root, File file) {
  final rootPath = root.path.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
  final filePath = file.path.replaceAll('\\', '/');
  return filePath.startsWith('$rootPath/')
      ? filePath.substring(rootPath.length + 1)
      : filePath;
}

String _basename(String path) {
  final normalized = path.replaceAll('\\', '/');
  final idx = normalized.lastIndexOf('/');
  return idx == -1 ? normalized : normalized.substring(idx + 1);
}

String _dirname(String path) {
  final normalized = path.replaceAll('\\', '/');
  final idx = normalized.lastIndexOf('/');
  return idx == -1 ? '' : normalized.substring(0, idx);
}
