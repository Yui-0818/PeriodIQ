// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:typed_data';

import 'package:periodiq/data/crypto/vault_crypto_isolate.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';

/// Verifies legacy PeriodIQ v3 password hashes formatted as
/// `pbkdf2_sha256$<iterations>$<salt_hex>$<hash_hex>` (`PiqSecurity.kt:20-73`,
/// `security.py:45-76`).
///
/// Allows low-iteration legacy strings and legacy passphrase lengths (no v4
/// 6-char minimum restriction during migration verification), while enforcing
/// [maxVerifyIterations] (`2_000_000`) as a DoS guard.
final class LegacyV3PasswordVerifier {
  static const String algorithm = 'pbkdf2_sha256';
  static const int saltBytes = 16;
  static const int keyBytes = 32;
  static const int maxVerifyIterations = 2000000;

  static final RegExp _digitsOnlyRegex = RegExp(r'^\d+$');

  final Pbkdf2Engine _engine;

  LegacyV3PasswordVerifier({Pbkdf2Engine? pbkdf2Engine})
      : _engine = pbkdf2Engine ?? Pbkdf2Engine.createPlatformDefault();

  /// Returns `true` iff [passphrase] matches [storedHash] using explicit UTF-8
  /// passphrase bytes and constant-time comparison. Never throws on malformed
  /// stored hashes.
  Future<bool> verify({
    required String passphrase,
    required String storedHash,
  }) async {
    if (storedHash != storedHash.trim()) {
      return false;
    }
    final parts = storedHash.split(r'$');
    if (parts.length != 4) {
      return false;
    }

    final algo = parts[0];
    final itersStr = parts[1];
    final saltHex = parts[2];
    final hashHex = parts[3];

    if (algo != algorithm || !_digitsOnlyRegex.hasMatch(itersStr)) {
      return false;
    }
    final iterations = int.tryParse(itersStr);
    if (iterations == null ||
        iterations < 1 ||
        iterations > maxVerifyIterations) {
      return false;
    }

    if (saltHex.length != saltBytes * 2 || hashHex.length != keyBytes * 2) {
      return false;
    }

    final salt = _decodeHexStrict(saltHex);
    final expected = _decodeHexStrict(hashHex);
    if (salt == null || expected == null) {
      if (salt != null) {
        VaultCryptoIsolate.zeroFill(salt);
      }
      if (expected != null) {
        VaultCryptoIsolate.zeroFill(expected);
      }
      return false;
    }

    Uint8List? actual;
    try {
      actual = await _engine.deriveKey(
        passphrase: passphrase,
        salt: salt,
        iterations: iterations,
        keyLength: keyBytes,
      );
      return _constantTimeEquals(actual, expected);
    } catch (_) {
      return false;
    } finally {
      if (actual != null) {
        VaultCryptoIsolate.zeroFill(actual);
      }
      VaultCryptoIsolate.zeroFill(salt);
      VaultCryptoIsolate.zeroFill(expected);
    }
  }

  /// Formats a v3 `pbkdf2_sha256$<iterations>$<salt_hex>$<hash_hex>` hash
  /// using explicit UTF-8 passphrase bytes.
  Future<String> hashForTesting({
    required String passphrase,
    Uint8List? salt,
    int iterations = 600000,
  }) async {
    final effectiveSalt = salt ?? VaultCryptoIsolate.generateRandomBytes(saltBytes);
    if (effectiveSalt.length != saltBytes) {
      throw ArgumentError.value(
        effectiveSalt.length,
        'salt',
        'Salt must be $saltBytes bytes.',
      );
    }
    final derived = await _engine.deriveKey(
      passphrase: passphrase,
      salt: effectiveSalt,
      iterations: iterations,
      keyLength: keyBytes,
    );
    try {
      return '$algorithm\$$iterations\$${_encodeLowerHex(effectiveSalt)}\$'
          '${_encodeLowerHex(derived)}';
    } finally {
      VaultCryptoIsolate.zeroFill(derived);
    }
  }

  static bool _constantTimeEquals(Uint8List a, Uint8List b) {
    if (a.length != b.length) {
      return false;
    }
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static Uint8List? _decodeHexStrict(String hex) {
    if (hex.length.isOdd) {
      return null;
    }
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      final hi = _hexNibble(hex.codeUnitAt(i * 2));
      final lo = _hexNibble(hex.codeUnitAt(i * 2 + 1));
      if (hi < 0 || lo < 0) {
        return null;
      }
      out[i] = (hi << 4) | lo;
    }
    return out;
  }

  static int _hexNibble(int codeUnit) {
    if (codeUnit >= 0x30 && codeUnit <= 0x39) {
      return codeUnit - 0x30;
    }
    if (codeUnit >= 0x61 && codeUnit <= 0x66) {
      return codeUnit - 0x61 + 10;
    }
    if (codeUnit >= 0x41 && codeUnit <= 0x46) {
      return codeUnit - 0x41 + 10;
    }
    return -1;
  }

  static String _encodeLowerHex(Uint8List bytes) {
    const hexChars = '0123456789abcdef';
    final buf = StringBuffer();
    for (final b in bytes) {
      buf.write(hexChars[(b >> 4) & 0x0f]);
      buf.write(hexChars[b & 0x0f]);
    }
    return buf.toString();
  }
}
