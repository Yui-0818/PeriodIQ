// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/rules/import_anomaly_gate.dart';
import 'package:periodiq/domain/rules/import_body_gate.dart';
import 'package:periodiq/domain/rules/import_model_params_validator.dart';
import 'package:periodiq/domain/vault/vault_models.dart';

void main() {
  group('ImportBodyGate', () {
    test('enforces 8 MiB raw UTF-8 byte gate before jsonDecode', () {
      const limit = ImportBodyGate.maxImportBytes;
      expect(limit, 8 * 1024 * 1024);

      // Malformed JSON exceeding 8 MiB must still fail with importTooLarge
      // (proving byte gate runs before jsonDecode).
      final overLimit = '{${'x' * limit}';
      expect(
        () => ImportBodyGate.parse(overLimit),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.importTooLarge,
          ),
        ),
      );

      // Exact 8 MiB invalid JSON reaches jsonDecode -> validationError.
      final exactLimitBadJson = 'x' * limit;
      expect(
        () => ImportBodyGate.parse(exactLimitBadJson),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );

      // Multi-byte UTF-8 check: 4-byte emoji counts as 4 bytes, not 2 UTF-16 units.
      final emojiOver = List<String>.filled((limit ~/ 4) + 1, '\u{1F319}').join();
      expect(
        () => ImportBodyGate.parse(emojiOver),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.importTooLarge,
          ),
        ),
      );
    });

    test('strips BOM, rejects U+FFFD, non-JSON, non-Map, and empty cycles', () {
      const withBom =
          '\uFEFF{"cycles":[{"period_start":"2026-01-01"}]}';
      final parsed = ImportBodyGate.parse(withBom);
      expect(parsed.cycles.length, 1);
      expect(parsed.dailyRecords, isNull); // absent -> preserve existing

      // Raw U+FFFD rejected
      expect(
        () => ImportBodyGate.parse(
          '{"cycles":[{"period_start":"2026-01-01","note":"\uFFFD"}]}',
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.invalidImport,
          ),
        ),
      );

      // Escaped \uFFFD rejected
      expect(
        () => ImportBodyGate.parse(
          r'{"cycles":[{"period_start":"2026-01-01","note":"\uFFFD"}]}',
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.invalidImport,
          ),
        ),
      );

      // Non-JSON rejected
      expect(
        () => ImportBodyGate.parse('{bad json}'),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );

      // Non-Map top-level rejected
      expect(
        () => ImportBodyGate.parse('[{"period_start":"2026-01-01"}]'),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );

      // Empty cycles rejected with emptyImport
      expect(
        () => ImportBodyGate.parse('{"cycles":[],"model_params":{}}'),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.emptyImport,
          ),
        ),
      );
      expect(
        () => ImportBodyGate.parse('{"model_params":{"prior_mean":28}}'),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.emptyImport,
          ),
        ),
      );
    });

    test('ignores untrusted allow_anomalies and rejects depth > 64 & lone surrogates',
        () {
      final parsed = ImportBodyGate.parse(
        '{"cycles":[{"period_start":"2026-01-01"}],"allow_anomalies":true}',
      );
      expect(parsed.allowAnomalies, isFalse);

      // Depth 30,000 (~60 KB) fails with validationError, never StackOverflowError (BKR-004).
      final deep =
          '{"cycles":[{"period_start":"2026-01-01"}],"x":${'[' * 30000}1${']' * 30000}}';
      expect(
        () => ImportBodyGate.parse(deep),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );

      // Lone UTF-16 surrogate rejected (BKR-018).
      expect(
        () => ImportBodyGate.parse(
          r'{"cycles":[{"period_start":"2026-01-01","note":"\uD800"}]}',
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.invalidImport,
          ),
        ),
      );
    });

    test('distinguishes daily_records absent vs [] vs explicit null', () {
      final absent = ImportBodyGate.parse(
        '{"cycles":[{"period_start":"2026-01-01"}]}',
      );
      expect(absent.dailyRecords, isNull);

      final emptyList = ImportBodyGate.parse(
        '{"cycles":[{"period_start":"2026-01-01"}],"daily_records":[]}',
      );
      expect(emptyList.dailyRecords, isNotNull);
      expect(emptyList.dailyRecords, isEmpty);

      expect(
        () => ImportBodyGate.parse(
          '{"cycles":[{"period_start":"2026-01-01"}],"daily_records":null}',
        ),
        throwsA(
          isA<DomainError>()
              .having(
                (DomainError e) => e.code,
                'code',
                DomainErrorCode.validationError,
              )
              .having((DomainError e) => e.field, 'field', 'daily_records'),
        ),
      );
    });
  });

  group('ImportAnomalyGate', () {
    final today = CalendarDate(2026, 12, 11);

    test('derives baseline only from incoming cycles sorted chronologically', () {
      // Unsorted incoming cycles: starts on 2026-03-01, 2026-01-01, 2026-02-01.
      // Chronological gaps: 2026-02-01 (+31d), 2026-03-01 (+28d).
      // Self-baseline median = (28 + 31) / 2 = 29.5. No anomalies!
      final unsortedValid = <Map<String, Object?>>[
        <String, Object?>{
          'period_start': '2026-03-01',
          'period_end': '2026-03-05',
        },
        <String, Object?>{
          'period_start': '2026-01-01',
          'period_end': '2026-01-05',
        },
        <String, Object?>{
          'period_start': '2026-02-01',
          'period_end': '2026-02-05',
        },
      ];
      expect(
        ImportAnomalyGate.evaluateList(unsortedValid, today: today),
        isEmpty,
      );
    });

    test('detects G1, G2, G3, G4, and G5 accurately', () {
      final cycles = <Map<String, Object?>>[
        <String, Object?>{
          'period_start': '2026-01-01',
          'period_end': '2026-01-05', // 5d ok
        },
        <String, Object?>{
          'period_start': '2026-01-29', // +28d ok
          'period_end': '2026-02-02', // 5d ok
        },
        <String, Object?>{
          'period_start': '2026-02-26', // +28d ok
          'period_end': '2026-03-02', // 5d ok
        },
        <String, Object?>{
          'period_start': '2026-03-03', // +5d -> G1 (<7), G3 (|5-28|=23>14)
          'period_end': '2026-03-03', // 1d -> G5 (<2)
        },
        <String, Object?>{
          'period_start': '2026-06-20', // +109d -> G1 (>90), G3, G4 (>90)
          'period_end': '2026-07-02', // 13d -> G5 (>10)
        },
        <String, Object?>{
          'period_start': '2026-12-12', // > today -> G2
          'period_end': '2026-12-16', // > today -> G2, +175d -> G1/G3/G4
        },
      ];

      final anomalies = ImportAnomalyGate.evaluateList(cycles, today: today);
      final codes = anomalies.map((ImportAnomaly a) => a.code).toSet();
      expect(codes, containsAll(<String>['G1', 'G2', 'G3', 'G4', 'G5']));
    });

    test('ignores forged cycle_length and period_days (BKR-008)', () {
      final forged = <Map<String, Object?>>[
        <String, Object?>{
          'period_start': '2026-01-01',
          'period_end': '2026-02-09',
          'period_days': 5,
        },
        <String, Object?>{
          'period_start': '2026-01-04',
          'period_end': '2026-01-06',
          'cycle_length': 28,
          'period_days': 3,
        },
      ];
      final anomalies = ImportAnomalyGate.evaluateList(forged, today: today);
      final codes = anomalies.map((ImportAnomaly a) => a.code).toSet();
      expect(codes, containsAll(<String>['G1', 'G5']));
    });
  });

  group('ImportModelParamsValidator', () {
    final predDate = CalendarDate(2026, 6, 1);

    test('handles null, empty string, Map, and preserves valid string verbatim', () {
      expect(ImportModelParamsValidator.normalize(null, predDate), '{}');
      expect(ImportModelParamsValidator.normalize('', predDate), '{}');

      const rawValid =
          '{"mean_cycle": 28.5, "prior_weight": 0.5, "n_records": 4, "n_eff": 3.2}';
      expect(
        ImportModelParamsValidator.normalize(rawValid, predDate),
        rawValid,
      );

      final normalizedMap = ImportModelParamsValidator.normalize(
        <String, Object?>{
          'mean_cycle': 28.0,
          'std_cycle': 2.5,
          'ema_cycle': 28.2,
          'prior_mean': 28.0,
          'prior_std': 7.0,
          'prior_weight': null,
          'n_records': null,
        },
        predDate,
      );
      expect(normalizedMap, contains('"mean_cycle":28.0'));
    });

    test('rejects bool, NaN, Infinity, float n_records, and out-of-range prior_weight', () {
      for (final bad in <Object?>[
        123,
        true,
        <Object?>[1, 2],
        '[1,2]',
        '{bad',
        <String, Object?>{'mean_cycle': double.nan},
        <String, Object?>{'std_cycle': double.infinity},
        <String, Object?>{'ema_cycle': null},
        <String, Object?>{'prior_mean': true},
        <String, Object?>{'prior_std': '28'},
        <String, Object?>{'prior_weight': 1.5},
        <String, Object?>{'prior_weight': -0.1},
        <String, Object?>{'n_records': -1},
        <String, Object?>{'n_records': 3.0},
        <String, Object?>{'n_records': true},
        <String, Object?>{'n_records': 100001},
        <String, Object?>{'std_cycle': -1.0},
        <String, Object?>{'mean_cycle': 1e7},
        <String, Object?>{'height_cm': 165},
        <String, Object?>{'bmi': 22.0},
        <String, Object?>{'extra_nan': double.nan},
        '{"mean_cycle":28.0,"mean_cycle":29.0}',
        '{"m\\u0065an_cycle":28.0,"mean_cycle":29.0}',
        '{"height_cm":165}',
        '{"pad":"${'a' * 9000}"}',
      ]) {
        expect(
          () => ImportModelParamsValidator.normalize(bad, predDate),
          throwsA(
            isA<DomainError>().having(
              (DomainError e) => e.code,
              'code',
              DomainErrorCode.invalidImport,
            ),
          ),
          reason: 'bad=$bad',
        );
      }
    });

    test('validates model_version whitelist', () {
      expect(
        ImportModelParamsValidator.validateModelVersion(
          <String, Object?>{},
          predDate,
        ),
        'unknown',
      );
      expect(
        ImportModelParamsValidator.validateModelVersion(
          <String, Object?>{'model_version': 'bayesian_v1'},
          predDate,
        ),
        'bayesian_v1',
      );
      for (final badVer in <Object?>[null, '', 'v99', 123]) {
        expect(
          () => ImportModelParamsValidator.validateModelVersion(
            <String, Object?>{'model_version': badVer},
            predDate,
          ),
          throwsA(
            isA<DomainError>().having(
              (DomainError e) => e.code,
              'code',
              DomainErrorCode.invalidImport,
            ),
          ),
        );
      }
    });
  });
}
