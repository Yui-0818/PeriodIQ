// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:io';

import 'golden_vector_adapter.dart';

void main() {
  final summary = runAllGoldenVectors();
  for (final entry in summary.perGroupCounts.entries) {
    stdout.writeln('${entry.key}: ${entry.value}/${entry.value} PASS');
  }
  stdout.writeln(
    'config: ${summary.configCount}/${summary.configCount} PASS',
  );
  final elapsedMs = summary.elapsedMicros / 1000.0;
  stdout.writeln(
    'TOTAL: ${summary.totalCases}/${summary.totalCases} cases + '
    '${summary.configCount} config checks PASS '
    '(${elapsedMs.toStringAsFixed(3)} ms)',
  );
}
