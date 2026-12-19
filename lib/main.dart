// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'bridge/headless_bridge_host.dart';

/// Headless Dart kernel entrypoint hosted by Android `MainActivity` and
/// Windows `WebView2Window` without initializing a Flutter UI tree.
@pragma('vm:entry-point')
Future<void> main() async {
  await HeadlessBridgeHost.start();
}
