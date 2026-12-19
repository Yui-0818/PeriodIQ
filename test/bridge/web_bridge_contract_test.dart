// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final Directory repoRoot = Directory.current;

  String readRepoFile(String relPath) {
    final File f = File(
      '${repoRoot.path}${Platform.pathSeparator}${relPath.replaceAll('/', Platform.pathSeparator)}',
    );
    expect(f.existsSync(), isTrue, reason: 'Missing required file: $relPath');
    return f.readAsStringSync();
  }

  group('Web & Native Host Bridge Contracts', () {
    test('bridge.js attaches PIQCore to window and globalThis and bounds optional timeoutMs', () {
      final String src = readRepoFile('web_frontend/js/core/bridge.js');
      expect(src, contains('const PIQCore ='));
      expect(src, contains('window.PIQCore = client'));
      expect(src, contains('globalThis.PIQCore = client'));
      expect(src, contains('function invoke(method, params, opts)'));
      expect(src, contains('opts.timeoutMs'));
      expect(src, contains('clearTimeout('));
    });

    test('index.html piq-boot CSS hides #pg-auth until bootstrap completes', () {
      final String html = readRepoFile('web_frontend/index.html');
      expect(
        html,
        contains(
          'html.piq-boot #app,html.piq-boot #dock,html.piq-boot #pg-auth{visibility:hidden!important}',
        ),
      );
    });

    test('api.auth.js starts in booting state and clears bootstrapError on status/lock sync', () {
      final String src = readRepoFile('web_frontend/js/core/api.auth.js');
      expect(src, contains("vaultState: 'booting'"));
      expect(src, contains('bootstrapError: null'));
      expect(src, contains('AUTH.bootstrapError = null;'));
    });

    test('api.domain.js surfaces bootError instead of masking bootstrap failures as locked', () {
      final String src = readRepoFile('web_frontend/js/core/api.domain.js');
      expect(src, contains("AUTH.vaultState = 'bootError';"));
      expect(src, contains('AUTH.bootstrapError = { code: code, message: message };'));
      expect(src, contains('resetForRetry: function ()'));
      expect(src, contains("E.text('BRIDGE_UNAVAILABLE')"));
    });

    test('auth.js defers opening while booting and renders bootError retry portal', () {
      final String src = readRepoFile('web_frontend/js/pages/auth.js');
      expect(src, contains("let mode = 'booting';"));
      expect(src, contains("st.vaultState === 'booting'"));
      expect(src, contains('buildBootErrorForm'));
      expect(src, contains("'bootError'"));
      expect(src, contains('window.__piqRetryBoot'));
      expect(src, isNot(contains('aria-describedby="auth.msg"')));
    });

    test('main.js uses bounded BOOT_RPC_OPTS and exposes __piqRetryBoot', () {
      final String src = readRepoFile('web_frontend/js/main.js');
      expect(src, contains('BOOT_RPC_OPTS'));
      expect(src, contains('timeoutMs: 15000'));
      expect(src, contains('let starting = false;'));
      expect(src, contains('window.__piqRetryBoot'));
    });

    test('Android MainActivity.kt preserves reqId, rejects bad tokens safely, and logs diagnostics', () {
      final String src = readRepoFile(
        'android/app/src/main/kotlin/io/github/yui0818/periodiq/MainActivity.kt',
      );
      expect(src, contains('PendingRpc'));
      expect(src, contains('bridge_ready'));
      expect(src, contains('js_callback_dropped'));
      expect(src, contains('rejected_bridge_token'));
    });

    test('Windows webview2_window.cpp rejects bad tokens with UNAUTHORIZED and resolves globalThis.PIQCore', () {
      final String src = readRepoFile('windows/runner/webview2_window.cpp');
      expect(src, contains('UNAUTHORIZED'));
      expect(src, contains('globalThis.PIQCore'));
    });
  });
}
