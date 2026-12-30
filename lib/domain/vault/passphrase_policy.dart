// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/domain/vault/vault_models.dart';

/// Pure-Dart validation rules for setting or changing the vault passphrase.
///
/// IMPORTANT (`CRV-010`): enforced strictly on NEW passphrase setup and
/// passphrase change — NEVER on `unlock()` or legacy v3 migration so existing
/// v4.1.0/v3 users are never locked out.
abstract final class PassphrasePolicy {
  static const int minChars = 6;
  static const int maxChars = 128;

  static const Set<String> _weakPassphrasesLower = <String>{
    '123456',
    '1234567',
    '12345678',
    '123456789',
    '1234567890',
    '654321',
    '7654321',
    '87654321',
    '987654321',
    '012345',
    '0123456789',
    'abcdef',
    'abcdefg',
    'abcdefgh',
    'fedcba',
    'qwerty',
    'qwertyui',
    'asdfgh',
    'zxcvbn',
    'password',
    'password1',
    'passw0rd',
    'letmein',
    'welcome',
    'admin1',
    'admin123',
    'periodiq',
    'iloveyou',
  };

  /// Returns `true` when [passphrase] contains invisible control, zero-width,
  /// or bidirectional formatting characters.
  static bool containsInvisibleOrControlChar(String passphrase) {
    for (final int r in passphrase.runes) {
      if (r <= 0x1F || (r >= 0x7F && r <= 0x9F)) {
        return true;
      }
      if (r == 0x00AD ||
          r == 0x034F ||
          r == 0x061C ||
          r == 0x180E ||
          r == 0x2028 ||
          r == 0x2029 ||
          r == 0xFEFF) {
        return true;
      }
      if ((r >= 0x200B && r <= 0x200F) ||
          (r >= 0x202A && r <= 0x202E) ||
          (r >= 0x2060 && r <= 0x206F)) {
        return true;
      }
    }
    return false;
  }

  static bool _isWeakPattern(String passphrase) {
    final String lower = passphrase.toLowerCase();
    if (_weakPassphrasesLower.contains(lower)) {
      return true;
    }
    final List<int> codePoints = lower.runes.toList(growable: false);
    if (codePoints.length >= minChars) {
      bool ascending = true;
      bool descending = true;
      for (int i = 1; i < codePoints.length; i++) {
        if (codePoints[i] - codePoints[i - 1] != 1) {
          ascending = false;
        }
        if (codePoints[i - 1] - codePoints[i] != 1) {
          descending = false;
        }
        if (!ascending && !descending) {
          break;
        }
      }
      if (ascending || descending) {
        return true;
      }
    }
    return false;
  }

  /// Returns `true` when [passphrase] satisfies all policy checks.
  static bool isValid(String passphrase) {
    if (passphrase.trim().isEmpty) {
      return false;
    }
    if (passphrase != passphrase.trim()) {
      return false;
    }
    if (containsInvisibleOrControlChar(passphrase)) {
      return false;
    }
    final codePoints = PyMath.unicodeCodePointLength(passphrase);
    if (codePoints < minChars || codePoints > maxChars) {
      return false;
    }
    if (passphrase.runes.toSet().length <= 1) {
      return false;
    }
    if (_isWeakPattern(passphrase)) {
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
    if (passphrase != passphrase.trim()) {
      throw const DomainError(
        code: DomainErrorCode.invalidPassphrase,
        message: 'Passphrase cannot start or end with whitespace.',
        field: 'passphrase',
      );
    }
    if (containsInvisibleOrControlChar(passphrase)) {
      throw const DomainError(
        code: DomainErrorCode.invalidPassphrase,
        message:
            'Passphrase cannot contain control, zero-width, or formatting characters.',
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
    if (_isWeakPattern(passphrase)) {
      throw const DomainError(
        code: DomainErrorCode.invalidPassphrase,
        message: 'Passphrase is too predictable; choose a stronger passphrase.',
        field: 'passphrase',
      );
    }
  }
}
