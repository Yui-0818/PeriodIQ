// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/entities/cycle.dart';
import 'package:periodiq/domain/entities/daily_record.dart';
import 'package:periodiq/domain/vault/vault_models.dart';

/// Result of parsing either a 2-column or 7-column PeriodIQ CSV file.
final class CsvCycleImportResult {
  final List<Cycle> cycles;
  final List<DailyRecord> dailyRecords;
  final bool isSevenColumn;

  const CsvCycleImportResult({
    required this.cycles,
    this.dailyRecords = const <DailyRecord>[],
    this.isSevenColumn = false,
  });
}

/// Pure-Dart codec for PeriodIQ 2-column (`period_start,period_end`) and
/// 7-column (`record_date,period_start,period_end,pain_present,pain_level,`
/// `flow_level,mood_level`) CSV import and export (`settings.py:96-107`,
/// `you.transfer.js:12-90`).
///
/// Never exports `DailyJournal` notes or `moodTags` (`V4-I05`).
abstract final class CsvCycleCodec {
  static const String header7Col =
      'record_date,period_start,period_end,pain_present,pain_level,'
      'flow_level,mood_level';
  static const int maxColumns = 64;
  static const int maxFieldLength = 4096;
  static const int maxRows = 65536;
  static const int maxOpenCycleExpansionDays = 3660;

  static const String _bom = '\uFEFF';
  static final RegExp _csvDateRegex =
      RegExp(r'^(\d{4})[/-](\d{1,2})[/-](\d{1,2})$');
  static final RegExp _digitsOnlyRegex = RegExp(r'^\d+$');

  /// Parses `YYYY-M-D` / `YYYY/M/D` (and mixed separators) into a real
  /// [CalendarDate], or returns `null` if invalid.
  static CalendarDate? tryParseCsvDate(String raw) {
    final trimmed = raw.trim();
    final match = _csvDateRegex.firstMatch(trimmed);
    if (match == null) {
      return null;
    }
    final year = int.tryParse(match.group(1)!);
    final month = int.tryParse(match.group(2)!);
    final day = int.tryParse(match.group(3)!);
    if (year == null || month == null || day == null) {
      return null;
    }
    if (year < CalendarDate.minYear ||
        year > CalendarDate.maxYear ||
        month < 1 ||
        month > 12) {
      return null;
    }
    final maxDay = CalendarDate.daysInMonth(year, month);
    if (day < 1 || day > maxDay) {
      return null;
    }
    return CalendarDate(year, month, day);
  }

  /// Parses either a 7-column exported CSV or a legacy 2-column CSV.
  ///
  /// - Strips leading UTF-8 BOM (`\uFEFF`) and skips blank lines.
  /// - Supports `YYYY-M-D` and `YYYY/M/D` date forms.
  /// - Allows arbitrary row order.
  /// - For 2-column CSV, treats the first unparseable non-empty line as a
  ///   header and ignores columns 3+.
  static CsvCycleImportResult parse(String raw) {
    final normalized = raw.startsWith(_bom) ? raw.substring(1) : raw;
    final rows = _parseCsvRows(normalized);

    final nonEmpty = <({int lineNumber, List<String> cells})>[];
    for (final row in rows) {
      if (row.cells.every((String c) => c.trim().isEmpty)) {
        continue;
      }
      nonEmpty.add(row);
    }

    if (nonEmpty.isEmpty) {
      throw const DomainError(
        code: DomainErrorCode.emptyImport,
        message: 'CSV file is empty.',
        field: 'csv',
      );
    }

    final first = nonEmpty.first;
    final hasRecordDateHeader = first.cells.any(
      (String c) => c.trim().toLowerCase() == 'record_date',
    );
    if (hasRecordDateHeader) {
      return _parseSevenColumn(nonEmpty);
    }

    if (first.cells.length >= 6 && tryParseCsvDate(first.cells[0]) != null) {
      throw DomainError(
        code: DomainErrorCode.invalidImport,
        message:
            'Line ${first.lineNumber}: 7-column CSV must start with a header '
            'containing record_date, period_start, and period_end.',
        field: 'csv',
      );
    }

    return _parseTwoColumn(nonEmpty);
  }

  /// Exports [cycles] sorted ascending by `periodStart` as a 7-column RFC 4180
  /// CSV (`\r\n` line endings, optional UTF-8 BOM).
  ///
  /// Ongoing cycles (`periodEnd == null`) expand through [today].
  static String exportCycles({
    required List<Cycle> cycles,
    List<DailyRecord> dailyRecords = const <DailyRecord>[],
    required CalendarDate today,
    bool includeBom = true,
  }) {
    final sortedCycles = List<Cycle>.of(cycles)
      ..sort((Cycle a, Cycle b) {
        final cmp = a.periodStart.compareTo(b.periodStart);
        if (cmp != 0) return cmp;
        return (a.id ?? 0).compareTo(b.id ?? 0);
      });

    final dailyByDate = <CalendarDate, DailyRecord>{
      for (final record in dailyRecords) record.recordDate: record,
    };

    final lines = <String>[header7Col];
    CalendarDate? prevOccupiedEnd;
    for (var i = 0; i < sortedCycles.length; i++) {
      final cycle = sortedCycles[i];
      if (cycle.periodStart > today) {
        continue;
      }
      var hasSuccessor = false;
      for (var j = i + 1; j < sortedCycles.length; j++) {
        final nextStart = sortedCycles[j].periodStart;
        if (nextStart > today) {
          break;
        }
        if (nextStart > cycle.periodStart) {
          hasSuccessor = true;
          break;
        }
      }
      final end = cycle.periodEnd;
      final isHistoricalOpen = end == null && hasSuccessor;
      if (prevOccupiedEnd != null && cycle.periodStart <= prevOccupiedEnd) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message:
              'Cannot export overlapping cycles as 7-column CSV at '
              '${cycle.periodStart.toIso()}.',
          field: 'period_start',
        );
      }
      final rawLast = end ?? (isHistoricalOpen ? cycle.periodStart : today);
      final last = rawLast > today ? today : rawLast;
      if (cycle.periodStart.daysUntil(last) > maxOpenCycleExpansionDays) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message:
              'Cycle ${cycle.periodStart.toIso()} expansion exceeds '
              '$maxOpenCycleExpansionDays days.',
          field: 'period_start',
        );
      }
      for (var d = cycle.periodStart; d <= last; d = d.plusDays(1)) {
        final record = dailyByDate[d];
        final isEndDay =
            (end != null && d == end) || (isHistoricalOpen && d == last);
        final cells = <String>[
          d.toIso(),
          d == cycle.periodStart ? '1' : '0',
          isEndDay ? '1' : '0',
          record == null ? '' : (record.painPresent ? '1' : '0'),
          (record != null && record.painPresent && record.painLevel != null)
              ? '${record.painLevel}'
              : '',
          record == null ? '' : '${record.flowLevel}',
          record == null ? '' : '${record.moodLevel}',
        ];
        lines.add(cells.map(escapeCell).join(','));
      }
      prevOccupiedEnd = last;
    }

    final body = lines.join('\r\n');
    return includeBom ? '$_bom$body' : body;
  }

  /// Applies formula-injection neutralization and RFC 4180 quoting when a cell
  /// contains `,`, `"`, `\r`, or `\n`.
  static String escapeCell(String value) {
    final safe = _startsWithFormulaPrefix(value) ? "'$value" : value;
    if (!safe.contains(',') &&
        !safe.contains('"') &&
        !safe.contains('\r') &&
        !safe.contains('\n')) {
      return safe;
    }
    final escaped = safe.replaceAll('"', '""');
    return '"$escaped"';
  }

  static bool _startsWithFormulaPrefix(String value) {
    if (value.isEmpty) {
      return false;
    }
    final first = value.codeUnitAt(0);
    return first == 0x3D || // '='
        first == 0x2B || // '+'
        first == 0x2D || // '-'
        first == 0x40 || // '@'
        first == 0x09 || // '\t'
        first == 0x0D; // '\r'
  }

  static CsvCycleImportResult _parseSevenColumn(
    List<({int lineNumber, List<String> cells})> nonEmpty,
  ) {
    final header = nonEmpty.first;
    final col = <String, int>{};
    for (var i = 0; i < header.cells.length; i++) {
      final key = header.cells[i].trim().toLowerCase();
      if (key.isNotEmpty && !col.containsKey(key)) {
        col[key] = i;
      }
    }

    for (final requiredCol in const <String>[
      'record_date',
      'period_start',
      'period_end',
    ]) {
      if (!col.containsKey(requiredCol)) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message:
              'Line ${header.lineNumber}: missing required CSV column '
              '$requiredCol.',
          field: 'csv',
        );
      }
    }

    final parsedRows = <_SevenColRow>[];
    for (var i = 1; i < nonEmpty.length; i++) {
      final row = nonEmpty[i];
      final ln = row.lineNumber;
      final cells = row.cells;

      String cellAt(String name) {
        final idx = col[name];
        if (idx == null || idx >= cells.length) {
          return '';
        }
        return cells[idx].trim();
      }

      final rawDate = cellAt('record_date');
      final date = tryParseCsvDate(rawDate);
      if (date == null) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message: 'Line $ln: invalid record_date "$rawDate".',
          field: 'record_date',
        );
      }

      final ps = _parseBit(cellAt('period_start'), 'period_start', ln);
      final pe = _parseBit(cellAt('period_end'), 'period_end', ln);

      final rawPainPresent = cellAt('pain_present');
      final bool? painPresent = rawPainPresent.isEmpty
          ? null
          : _parseBit(rawPainPresent, 'pain_present', ln) == 1;
      final painLevel = _parseLevel(cellAt('pain_level'), 'pain_level', ln);
      final flowLevel = _parseLevel(cellAt('flow_level'), 'flow_level', ln);
      final moodLevel = _parseLevel(cellAt('mood_level'), 'mood_level', ln);

      if (painPresent == true && painLevel == null) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message:
              'Line $ln: pain_level is required when pain_present is 1.',
          field: 'pain_level',
        );
      }
      if (painPresent == false && painLevel != null) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message: 'Line $ln: pain_level must be empty when pain_present is 0.',
          field: 'pain_level',
        );
      }

      final effectivePain = painPresent ?? (painLevel != null);
      final DailyRecord? daily;
      if (flowLevel != null && moodLevel != null) {
        daily = DailyRecord(
          recordDate: date,
          painPresent: effectivePain,
          painLevel: effectivePain ? painLevel : null,
          flowLevel: flowLevel,
          moodLevel: moodLevel,
        );
      } else {
        daily = null;
      }

      parsedRows.add(
        _SevenColRow(
          date: date,
          lineNumber: ln,
          isStart: ps == 1,
          isEnd: pe == 1,
          daily: daily,
        ),
      );
    }

    parsedRows.sort((_SevenColRow a, _SevenColRow b) {
      final cmp = a.date.compareTo(b.date);
      return cmp != 0 ? cmp : a.lineNumber.compareTo(b.lineNumber);
    });

    final cycles = <Cycle>[];
    final dailyRecords = <DailyRecord>[];
    CalendarDate? openStart;
    CalendarDate? prevDate;

    for (final row in parsedRows) {
      if (prevDate != null && row.date == prevDate) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message:
              'Line ${row.lineNumber}: duplicate record_date '
              '${row.date.toIso()}.',
          field: 'record_date',
        );
      }

      if (openStart == null) {
        if (!row.isStart) {
          throw DomainError(
            code: DomainErrorCode.invalidImport,
            message:
                'Line ${row.lineNumber}: period day ${row.date.toIso()} '
                'appears without an opening period_start=1.',
            field: 'period_start',
          );
        }
        openStart = row.date;
      } else {
        if (row.isStart) {
          throw DomainError(
            code: DomainErrorCode.invalidImport,
            message:
                'Line ${row.lineNumber}: new period_start=1 before cycle '
                '${openStart.toIso()} closed.',
            field: 'period_start',
          );
        }
        if (row.date != prevDate!.plusDays(1)) {
          throw DomainError(
            code: DomainErrorCode.invalidImport,
            message:
                'Line ${row.lineNumber}: gap between ${prevDate.toIso()} and '
                '${row.date.toIso()} inside an open cycle.',
            field: 'record_date',
          );
        }
      }

      if (row.daily != null) {
        dailyRecords.add(row.daily!);
      }

      if (row.isEnd) {
        cycles.add(
          Cycle(
            periodStart: openStart,
            periodEnd: row.date,
            periodDays: openStart.daysUntil(row.date) + 1,
          ),
        );
        openStart = null;
      }

      prevDate = row.date;
    }

    if (openStart != null) {
      cycles.add(Cycle(periodStart: openStart, periodEnd: null));
    }

    if (cycles.isEmpty) {
      throw const DomainError(
        code: DomainErrorCode.emptyImport,
        message: 'CSV contains no usable cycle rows.',
        field: 'csv',
      );
    }

    return CsvCycleImportResult(
      cycles: List<Cycle>.unmodifiable(cycles),
      dailyRecords: List<DailyRecord>.unmodifiable(dailyRecords),
      isSevenColumn: true,
    );
  }

  static CsvCycleImportResult _parseTwoColumn(
    List<({int lineNumber, List<String> cells})> nonEmpty,
  ) {
    final cycles = <Cycle>[];

    for (var i = 0; i < nonEmpty.length; i++) {
      final row = nonEmpty[i];
      final rawStart = row.cells.isEmpty ? '' : row.cells[0].trim();
      final start = tryParseCsvDate(rawStart);
      if (start == null) {
        if (i == 0) {
          // Treat the first unparseable non-empty line as header.
          continue;
        }
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message:
              'Line ${row.lineNumber}: invalid period_start "$rawStart".',
          field: 'period_start',
        );
      }

      final rawEnd = row.cells.length > 1 ? row.cells[1].trim() : '';
      CalendarDate? end;
      if (rawEnd.isNotEmpty) {
        end = tryParseCsvDate(rawEnd);
        if (end == null) {
          throw DomainError(
            code: DomainErrorCode.invalidImport,
            message: 'Line ${row.lineNumber}: invalid period_end "$rawEnd".',
            field: 'period_end',
          );
        }
        if (end < start) {
          throw DomainError(
            code: DomainErrorCode.invalidImport,
            message:
                'Line ${row.lineNumber}: period_end (${end.toIso()}) cannot '
                'precede period_start (${start.toIso()}).',
            field: 'period_end',
          );
        }
      }

      cycles.add(
        Cycle(
          periodStart: start,
          periodEnd: end,
          periodDays: end == null ? null : start.daysUntil(end) + 1,
        ),
      );
    }

    if (cycles.isEmpty) {
      throw const DomainError(
        code: DomainErrorCode.emptyImport,
        message: 'CSV contains no usable cycle rows.',
        field: 'csv',
      );
    }

    return CsvCycleImportResult(cycles: List<Cycle>.unmodifiable(cycles));
  }

  static int _parseBit(String raw, String field, int lineNumber) {
    if (raw == '1') return 1;
    if (raw == '0') return 0;
    throw DomainError(
      code: DomainErrorCode.invalidImport,
      message: 'Line $lineNumber: $field must be 0 or 1, got "$raw".',
      field: field,
    );
  }

  static int? _parseLevel(String raw, String field, int lineNumber) {
    if (raw.isEmpty) return null;
    if (!_digitsOnlyRegex.hasMatch(raw)) {
      throw DomainError(
        code: DomainErrorCode.invalidImport,
        message: 'Line $lineNumber: $field must be an integer in 1..10.',
        field: field,
      );
    }
    final parsed = int.tryParse(raw);
    if (parsed == null || parsed < 1 || parsed > 10) {
      throw DomainError(
        code: DomainErrorCode.invalidImport,
        message: 'Line $lineNumber: $field must be in 1..10.',
        field: field,
      );
    }
    return parsed;
  }

  static List<({int lineNumber, List<String> cells})> _parseCsvRows(
    String text,
  ) {
    final rows = <({int lineNumber, List<String> cells})>[];
    final currentCells = <String>[];
    final fieldBuffer = StringBuffer();
    var inQuotes = false;
    var afterClosingQuote = false;
    var atFieldStart = true;
    var rowStartLine = 1;
    var line = 1;

    void pushCell() {
      if (currentCells.length >= maxColumns) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message: 'Line $rowStartLine: CSV row exceeds $maxColumns columns.',
          field: 'csv',
        );
      }
      currentCells.add(fieldBuffer.toString().trim());
      fieldBuffer.clear();
      atFieldStart = true;
      afterClosingQuote = false;
    }

    void emitRow() {
      // Skip blank lines inline without allocating row objects (`DATA-008`).
      final isBlank = currentCells.every((String c) => c.isEmpty);
      if (!isBlank) {
        if (rows.length >= maxRows) {
          throw const DomainError(
            code: DomainErrorCode.validationError,
            message: 'CSV file exceeds maximum row limit ($maxRows).',
            field: 'csv',
          );
        }
        rows.add(
          (lineNumber: rowStartLine, cells: List<String>.of(currentCells)),
        );
      }
      currentCells.clear();
    }

    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            if (fieldBuffer.length >= maxFieldLength) {
              throw DomainError(
                code: DomainErrorCode.invalidImport,
                message:
                    'Line $rowStartLine: CSV field exceeds $maxFieldLength characters.',
                field: 'csv',
              );
            }
            fieldBuffer.write('"');
            i++;
          } else {
            inQuotes = false;
            afterClosingQuote = true;
          }
        } else {
          if (ch == '\n') {
            line++;
          }
          if (fieldBuffer.length >= maxFieldLength) {
            throw DomainError(
              code: DomainErrorCode.invalidImport,
              message:
                  'Line $rowStartLine: CSV field exceeds $maxFieldLength characters.',
              field: 'csv',
            );
          }
          fieldBuffer.write(ch);
        }
        continue;
      }

      if (afterClosingQuote) {
        if (ch == ' ' || ch == '\t') {
          continue;
        }
        if (ch == ',') {
          pushCell();
          continue;
        }
        if (ch == '\r' || ch == '\n') {
          if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') {
            i++;
          }
          pushCell();
          emitRow();
          line++;
          rowStartLine = line;
          continue;
        }
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message:
              'Line $rowStartLine: unexpected character "$ch" after closing quote.',
          field: 'csv',
        );
      }

      if (atFieldStart && ch == '"') {
        inQuotes = true;
        atFieldStart = false;
        continue;
      }

      if (atFieldStart && (ch == ' ' || ch == '\t')) {
        // Single O(n) forward skip across leading spaces/tabs (BKR-003).
        var j = i;
        while (j < text.length) {
          final ws = text.codeUnitAt(j);
          if (ws != 0x20 && ws != 0x09) {
            break;
          }
          j++;
        }
        if (j < text.length && text.codeUnitAt(j) == 0x22) {
          i = j - 1;
          continue;
        }
        if (j < text.length) {
          final next = text.codeUnitAt(j);
          if (next == 0x2C || next == 0x0D || next == 0x0A) {
            i = j - 1;
            continue;
          }
        }
        final wsLen = j - i;
        if (fieldBuffer.length + wsLen > maxFieldLength) {
          throw DomainError(
            code: DomainErrorCode.invalidImport,
            message:
                'Line $rowStartLine: CSV field exceeds $maxFieldLength characters.',
            field: 'csv',
          );
        }
        fieldBuffer.write(text.substring(i, j));
        atFieldStart = false;
        i = j - 1;
        continue;
      }

      if (ch == ',') {
        pushCell();
        continue;
      }

      if (ch == '\r' || ch == '\n') {
        if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') {
          i++;
        }
        pushCell();
        emitRow();
        line++;
        rowStartLine = line;
        continue;
      }

      if (fieldBuffer.length >= maxFieldLength) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message:
              'Line $rowStartLine: CSV field exceeds $maxFieldLength characters.',
          field: 'csv',
        );
      }
      fieldBuffer.write(ch);
      atFieldStart = false;
    }

    if (inQuotes) {
      throw DomainError(
        code: DomainErrorCode.invalidImport,
        message: 'Line $rowStartLine: unterminated quoted CSV field.',
        field: 'csv',
      );
    }

    if (fieldBuffer.isNotEmpty || currentCells.isNotEmpty || afterClosingQuote) {
      pushCell();
      emitRow();
    }

    return rows;
  }
}

final class _SevenColRow {
  final CalendarDate date;
  final int lineNumber;
  final bool isStart;
  final bool isEnd;
  final DailyRecord? daily;

  const _SevenColRow({
    required this.date,
    required this.lineNumber,
    required this.isStart,
    required this.isEnd,
    required this.daily,
  });
}
