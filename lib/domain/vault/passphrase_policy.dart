// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/domain/vault/vault_models.dart';

/// Pure-Dart validation rules for setting or changing the vault passphrase.
abstract final class PassphrasePolicy {
  static const int minChars = 6;
  static const int maxChars = 128;

  /// Returns `true` when [passphrase] satisfies all policy checks.
  static bool isValid(String passphrase) {
    if (passphrase.trim().isEmpty) {
      return false;
    }
    final codePoints = PyMath.unicodeCodePointLength(passphrase);
    if (codePoints < minChars || codePoints > maxChars) {
      return false;
    }
    if (passphrase.runes.toSet().length <= 1) {
      return false;
    }
    return true;
  }

  /// Validates [passphrase], throwing [DomainErrorCode.invalidPassphrase] if
  /// any requirement is violated.
  static void validate(String passphrase) {
    if (passphrase.trim().isEmpty) {
      throw const DomainError(
        code: DomainErrorCode.invalidPassphrase,
        message: 'Passphrase cannot be empty or whitespace-only.',
        field: 'passphrase',
      );
    }
    final codePoints = PyMath.unicodeCodePointLength(passphrase);
    if (codePoints < minChars || codePoints > maxChars) {
      throw const DomainError(
        code: DomainErrorCode.invalidPassphrase,
        message:
            'Passphrase length must be between $minChars and $maxChars '
            'characters.',
        field: 'passphrase',
      );
    }
    if (passphrase.runes.toSet().length <= 1) {
      throw const DomainError(
        code: DomainErrorCode.invalidPassphrase,
        message: 'Passphrase cannot consist of a single repeated character.',
        field: 'passphrase',
      );
    }
  }
}
