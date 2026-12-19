// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:periodiq/domain/rules/import_body_gate.dart';
import 'package:periodiq/domain/vault/vault_models.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';

/// AES-256-GCM wrapped Data Encryption Key (DEK) bundle stored in metadata.
final class WrappedDek {
  final Uint8List cipherText;
  final Uint8List nonce;
  final Uint8List macBytes;

  WrappedDek({
    required Uint8List cipherText,
    required Uint8List nonce,
    required Uint8List macBytes,
  })  : cipherText = Uint8List.fromList(cipherText),
        nonce = Uint8List.fromList(nonce),
        macBytes = Uint8List.fromList(macBytes);
}

/// Envelope cryptography, memory zeroing, and background isolate offload for
/// encrypted snapshots and 8 MiB import payload parsing.
abstract final class VaultCryptoIsolate {
  static const int dekLengthBytes = 32;
  static const int kekLengthBytes = 32;
  static const int saltLengthBytes = 16;
  static const int nonceLengthBytes = 12;
  static const int macLengthBytes = 16;
  static const int blobVersion = 1;
  static const List<int> blobMagic = <int>[0x50, 0x49, 0x51, 0x31]; // "PIQ1"
  static const int _blobHeaderLength =
      4 + 1 + nonceLengthBytes + macLengthBytes;

  /// Generates [length] cryptographically secure random bytes.
  static Uint8List generateRandomBytes(int length) {
    if (length < 0) {
      throw RangeError.value(length, 'length', 'Length must be non-negative.');
    }
    return _secureRandomBytes(length);
  }

  /// Overwrites every byte in [bytes] with `0`.
  static void zeroFill(Uint8List bytes) {
    bytes.fillRange(0, bytes.length, 0);
  }

  /// Derives a 32-byte Key Encryption Key (KEK) using [Pbkdf2Engine].
  static Future<Uint8List> deriveKek({
    required String passphrase,
    required Uint8List salt,
    int iterations = 600000,
    Pbkdf2Engine? engine,
  }) {
    final resolvedEngine = engine ?? Pbkdf2Engine.createPlatformDefault();
    return resolvedEngine.deriveKey(
      passphrase: passphrase,
      salt: salt,
      iterations: iterations,
      keyLength: kekLengthBytes,
    );
  }

  /// Wraps a 32-byte [dek] under [kek] using AES-256-GCM.
  static Future<WrappedDek> wrapDek(Uint8List dek, Uint8List kek) async {
    _requireLength(dek, dekLengthBytes, 'dek');
    _requireLength(kek, kekLengthBytes, 'kek');

    final cipher = AesGcm.with256bits();
    final nonce = generateRandomBytes(nonceLengthBytes);
    final secretKey = SecretKey(Uint8List.fromList(kek));
    final box = await cipher.encrypt(
      dek,
      secretKey: secretKey,
      nonce: nonce,
    );
    return WrappedDek(
      cipherText: Uint8List.fromList(box.cipherText),
      nonce: Uint8List.fromList(box.nonce),
      macBytes: Uint8List.fromList(box.mac.bytes),
    );
  }

  /// Unwraps a [WrappedDek] under [kek] using AES-256-GCM.
  ///
  /// Throws [DomainErrorCode.wrongPassphrase] when MAC verification fails.
  static Future<Uint8List> unwrapDek(
    WrappedDek wrapped,
    Uint8List kek,
  ) async {
    _requireLength(kek, kekLengthBytes, 'kek');
    if (wrapped.nonce.length != nonceLengthBytes ||
        wrapped.macBytes.length != macLengthBytes ||
        wrapped.cipherText.length != dekLengthBytes) {
      throw const DomainError(
        code: DomainErrorCode.wrongPassphrase,
        message: 'Wrapped DEK bundle is invalid.',
        field: 'passphrase',
      );
    }

    final cipher = AesGcm.with256bits();
    final box = SecretBox(
      wrapped.cipherText,
      nonce: wrapped.nonce,
      mac: Mac(wrapped.macBytes),
    );
    try {
      final plain = await cipher.decrypt(
        box,
        secretKey: SecretKey(Uint8List.fromList(kek)),
      );
      final dek = Uint8List.fromList(plain);
      if (dek.length != dekLengthBytes) {
        zeroFill(dek);
        throw const DomainError(
          code: DomainErrorCode.wrongPassphrase,
          message: 'Unwrapped DEK has unexpected length.',
          field: 'passphrase',
        );
      }
      return dek;
    } on SecretBoxAuthenticationError {
      throw const DomainError(
        code: DomainErrorCode.wrongPassphrase,
        message: 'Incorrect passphrase.',
        field: 'passphrase',
      );
    }
  }

  /// Encrypts [plaintext] with [dek] using AES-256-GCM inside `Isolate.run`.
  ///
  /// Binary envelope format:
  /// `[4B magic "PIQ1"][1B version=1][12B nonce][16B mac][ciphertext]`.
  static Future<Uint8List> encryptBytesInIsolate(
    Uint8List plaintext,
    Uint8List dek,
  ) {
    _requireLength(dek, dekLengthBytes, 'dek');
    final plainCopy = Uint8List.fromList(plaintext);
    final dekCopy = Uint8List.fromList(dek);
    return Isolate.run<Uint8List>(() async {
      final cipher = AesGcm.with256bits();
      final nonce = _secureRandomBytes(nonceLengthBytes);
      try {
        final box = await cipher.encrypt(
          plainCopy,
          secretKey: SecretKey(dekCopy),
          nonce: nonce,
        );
        final out = Uint8List(_blobHeaderLength + box.cipherText.length);
        var offset = 0;
        out.setRange(offset, offset + blobMagic.length, blobMagic);
        offset += blobMagic.length;
        out[offset++] = blobVersion;
        out.setRange(offset, offset + nonceLengthBytes, box.nonce);
        offset += nonceLengthBytes;
        out.setRange(offset, offset + macLengthBytes, box.mac.bytes);
        offset += macLengthBytes;
        out.setRange(offset, out.length, box.cipherText);
        return out;
      } finally {
        zeroFill(dekCopy);
        zeroFill(plainCopy);
      }
    });
  }

  /// Decrypts a `"PIQ1"` envelope [blob] with [dek] inside `Isolate.run`.
  static Future<Uint8List> decryptBytesInIsolate(
    Uint8List blob,
    Uint8List dek,
  ) {
    _requireLength(dek, dekLengthBytes, 'dek');
    final blobCopy = Uint8List.fromList(blob);
    final dekCopy = Uint8List.fromList(dek);
    return Isolate.run<Uint8List>(() async {
      try {
        if (blobCopy.length < _blobHeaderLength) {
          throw const FormatException('Encrypted payload is truncated.');
        }
        for (var i = 0; i < blobMagic.length; i++) {
          if (blobCopy[i] != blobMagic[i]) {
            throw const FormatException('Invalid encrypted payload magic.');
          }
        }
        final version = blobCopy[blobMagic.length];
        if (version != blobVersion) {
          throw FormatException(
            'Unsupported encrypted payload version: $version',
          );
        }
        final nonceStart = blobMagic.length + 1;
        final macStart = nonceStart + nonceLengthBytes;
        final cipherStart = macStart + macLengthBytes;
        final nonce = blobCopy.sublist(nonceStart, macStart);
        final macBytes = blobCopy.sublist(macStart, cipherStart);
        final cipherText = blobCopy.sublist(cipherStart);

        final cipher = AesGcm.with256bits();
        final box = SecretBox(
          cipherText,
          nonce: nonce,
          mac: Mac(macBytes),
        );
        try {
          final plain = await cipher.decrypt(
            box,
            secretKey: SecretKey(dekCopy),
          );
          return Uint8List.fromList(plain);
        } on SecretBoxAuthenticationError {
          throw const FormatException(
            'Encrypted payload authentication failed.',
          );
        }
      } finally {
        zeroFill(dekCopy);
      }
    });
  }

  /// Decodes UTF-8 and validates an 8 MiB import payload via [ImportBodyGate]
  /// inside `Isolate.run`.
  static Future<ParsedImportBody> parseImportPayloadInIsolate(
    Uint8List rawBytes,
  ) {
    final bytesCopy = Uint8List.fromList(rawBytes);
    return Isolate.run<ParsedImportBody>(
      () => ImportBodyGate.parseBytes(bytesCopy),
    );
  }

  static void _requireLength(Uint8List bytes, int expected, String name) {
    if (bytes.length != expected) {
      throw ArgumentError.value(
        bytes.length,
        name,
        '$name must be exactly $expected bytes.',
      );
    }
  }
}

Uint8List _secureRandomBytes(int length) {
  final random = Random.secure();
  final out = Uint8List(length);
  for (var i = 0; i < length; i++) {
    out[i] = random.nextInt(256);
  }
  return out;
}
