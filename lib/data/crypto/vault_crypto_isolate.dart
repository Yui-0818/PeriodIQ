// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:periodiq/core/sha256_pure.dart';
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

  void zeroize() {
    VaultCryptoIsolate.zeroFill(cipherText);
    VaultCryptoIsolate.zeroFill(nonce);
    VaultCryptoIsolate.zeroFill(macBytes);
  }
}

/// Envelope cryptography, memory zeroing, and background isolate offload for
/// encrypted snapshots and 8 MiB import payload parsing (`CRV-002`, `CRV-003`).
///
/// Residual runtime limits documented honestly:
/// - Immutable Dart `String` passphrases cannot be overwritten in-place by pure
///   Dart code.
/// - `cryptography 2.9.0`'s pure-Dart AES-GCM implementation does not expose a
///   hook to zero its internally expanded `Uint32List` round-key schedule.
/// All caller-controlled and isolate-transferred `Uint8List` buffers and
/// `SecretKeyData` wrappers are deterministically zeroed/destroyed in `finally`.
abstract final class VaultCryptoIsolate {
  static const int dekLengthBytes = 32;
  static const int kekLengthBytes = 32;
  static const int saltLengthBytes = 16;
  static const int nonceLengthBytes = 12;
  static const int macLengthBytes = 16;
  static const int metaMacLengthBytes = 32;

  /// Legacy v4.1.0 pre-AAD blob version (accepted read-only for compatibility).
  static const int blobVersionV1 = 1;

  /// Current v4.1.1 AAD-bound blob version.
  static const int blobVersionV2 = 2;

  /// Backward-compatible alias pointing to [blobVersionV1].
  static const int blobVersion = blobVersionV1;

  static const int snapshotPurposePreImport = 1;
  static const List<int> blobMagic = <int>[0x50, 0x49, 0x51, 0x31]; // "PIQ1"
  static const int _blobHeaderLength =
      4 + 1 + nonceLengthBytes + macLengthBytes;

  static const List<int> _dekAadTag = <int>[
    0x50, 0x49, 0x51, 0x2d, 0x44, 0x45, 0x4b, 0x2d, 0x56, 0x32, // "PIQ-DEK-V2"
  ];
  static const List<int> _metaMacKeyTag = <int>[
    0x50, 0x49, 0x51, 0x2d, 0x4d, 0x45, 0x54, 0x41,
    0x2d, 0x4d, 0x41, 0x43, 0x2d, 0x56, 0x32, // "PIQ-META-MAC-V2"
  ];
  static const List<int> _metaMacPayloadTag = <int>[
    0x50, 0x49, 0x51, 0x2d, 0x4d, 0x45, 0x54, 0x41, 0x2d, 0x56, 0x32, // "PIQ-META-V2"
  ];

  /// Generates [length] cryptographically secure random bytes.
  static Uint8List generateRandomBytes(int length) {
    if (length < 0) {
      throw RangeError.value(length, 'length', 'Length must be non-negative.');
    }
    return _secureRandomBytes(length);
  }

  /// Generates a 128-bit lowercase hexadecimal marker identifier (32 hex chars).
  static String generateMarkerIdHex() {
    final Uint8List raw = generateRandomBytes(16);
    const String hex = '0123456789abcdef';
    final StringBuffer sb = StringBuffer();
    try {
      for (final int b in raw) {
        sb.write(hex[(b >> 4) & 0x0f]);
        sb.write(hex[b & 0x0f]);
      }
      return sb.toString();
    } finally {
      zeroFill(raw);
    }
  }

  /// Overwrites every byte in [bytes] with `0`.
  static void zeroFill(Uint8List bytes) {
    bytes.fillRange(0, bytes.length, 0);
  }

  /// Constant-time equality comparison for equal-length digests/MACs.
  static bool constantTimeEquals(Uint8List a, Uint8List b) {
    if (a.length != b.length) {
      return false;
    }
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// Builds canonical length-prefixed AAD bytes for Layer 1 (`VaultMeta v2`)
  /// DEK wrapping: binds immutable cryptographic parameters and [metaEpoch].
  static Uint8List buildDekAad({
    required int schemaVersion,
    required String kdfAlgo,
    required int kdfIterations,
    required Uint8List saltBytes,
    required int metaEpoch,
  }) {
    final BytesBuilder builder = BytesBuilder(copy: false);
    builder.add(_dekAadTag);
    _addUint32Be(builder, schemaVersion);
    _addLengthPrefixedUtf8(builder, kdfAlgo);
    _addUint32Be(builder, kdfIterations);
    _addLengthPrefixedBytes(builder, saltBytes);
    _addUint64Be(builder, metaEpoch);
    return builder.takeBytes();
  }

  /// Builds canonical length-prefixed payload bytes for Layer 2 (`VaultMeta v2`)
  /// DEK-derived HMAC-SHA256 authenticating both parameters and mutable flags.
  static Uint8List buildMetaMacPayload({
    required int schemaVersion,
    required String kdfAlgo,
    required int kdfIterations,
    required String saltBase64,
    required int metaEpoch,
    required bool noPassphraseEnabled,
    required String migrationStage,
    required bool migrationPendingLegacyCleanup,
    required String? migrationMarkerId,
    required String? pendingCorruptionNotice,
  }) {
    final BytesBuilder builder = BytesBuilder(copy: false);
    builder.add(_metaMacPayloadTag);
    _addUint32Be(builder, schemaVersion);
    _addLengthPrefixedUtf8(builder, kdfAlgo);
    _addUint32Be(builder, kdfIterations);
    _addLengthPrefixedUtf8(builder, saltBase64);
    _addUint64Be(builder, metaEpoch);
    builder.addByte(noPassphraseEnabled ? 1 : 0);
    _addLengthPrefixedUtf8(builder, migrationStage);
    builder.addByte(migrationPendingLegacyCleanup ? 1 : 0);
    _addLengthPrefixedNullableUtf8(builder, migrationMarkerId);
    _addLengthPrefixedNullableUtf8(builder, pendingCorruptionNotice);
    return builder.takeBytes();
  }

  /// Computes a 32-byte HMAC-SHA256 over [canonicalPayload] using a domain-
  /// separated subkey `SHA256("PIQ-META-MAC-V2" || dek)` (`ERR-09`, `CRV-002`).
  static Future<Uint8List> computeMetaMac({
    required Uint8List canonicalPayload,
    required Uint8List dek,
  }) async {
    _requireLength(dek, dekLengthBytes, 'dek');
    final Uint8List subkeyInput = Uint8List(_metaMacKeyTag.length + dek.length);
    Uint8List? subkey;
    SecretKeyData? keyData;
    try {
      subkeyInput.setRange(0, _metaMacKeyTag.length, _metaMacKeyTag);
      subkeyInput.setRange(_metaMacKeyTag.length, subkeyInput.length, dek);
      subkey = Sha256Pure.digest(subkeyInput);
      keyData = SecretKeyData(Uint8List.fromList(subkey));
      final Mac mac = await Hmac.sha256().calculateMac(
        canonicalPayload,
        secretKey: keyData,
      );
      return Uint8List.fromList(mac.bytes);
    } finally {
      keyData?.destroy();
      if (subkey != null) {
        zeroFill(subkey);
      }
      zeroFill(subkeyInput);
    }
  }

  /// Builds canonical length-prefixed AAD bytes for `"PIQ1"` v2 snapshots:
  /// `magic("PIQ1") || u8(version) || u8(purpose) || u32be(len) || utf8(snapshotId)`.
  static Uint8List buildSnapshotAad({
    required String snapshotId,
    int purpose = snapshotPurposePreImport,
    int version = blobVersionV2,
  }) {
    final BytesBuilder builder = BytesBuilder(copy: false);
    builder.add(blobMagic);
    builder.addByte(version & 0xff);
    builder.addByte(purpose & 0xff);
    _addLengthPrefixedUtf8(builder, snapshotId);
    return builder.takeBytes();
  }

  /// Returns the `"PIQ1"` header version byte, or `null` if truncated or magic
  /// does not match.
  static int? peekBlobVersion(Uint8List blob) {
    if (blob.length < _blobHeaderLength) {
      return null;
    }
    for (int i = 0; i < blobMagic.length; i++) {
      if (blob[i] != blobMagic[i]) {
        return null;
      }
    }
    return blob[blobMagic.length];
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

  /// Wraps a 32-byte [dek] under [kek] using AES-256-GCM with optional [aad].
  static Future<WrappedDek> wrapDek(
    Uint8List dek,
    Uint8List kek, {
    Uint8List? aad,
  }) async {
    _requireLength(dek, dekLengthBytes, 'dek');
    _requireLength(kek, kekLengthBytes, 'kek');

    final cipher = AesGcm.with256bits();
    final nonce = generateRandomBytes(nonceLengthBytes);
    final kekCopy = Uint8List.fromList(kek);
    final secretKeyData = SecretKeyData(kekCopy);
    try {
      final box = await cipher.encrypt(
        dek,
        secretKey: secretKeyData,
        nonce: nonce,
        aad: aad ?? const <int>[],
      );
      return WrappedDek(
        cipherText: Uint8List.fromList(box.cipherText),
        nonce: Uint8List.fromList(box.nonce),
        macBytes: Uint8List.fromList(box.mac.bytes),
      );
    } finally {
      secretKeyData.destroy();
      zeroFill(kekCopy);
    }
  }

  /// Unwraps a [WrappedDek] under [kek] using AES-256-GCM with optional [aad].
  ///
  /// Throws [DomainErrorCode.wrongPassphrase] when MAC/AAD verification fails.
  static Future<Uint8List> unwrapDek(
    WrappedDek wrapped,
    Uint8List kek, {
    Uint8List? aad,
  }) async {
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
    final kekCopy = Uint8List.fromList(kek);
    final secretKeyData = SecretKeyData(kekCopy);
    List<int>? plain;
    try {
      plain = await cipher.decrypt(
        box,
        secretKey: secretKeyData,
        aad: aad ?? const <int>[],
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
    } finally {
      if (plain != null) {
        if (plain is Uint8List) {
          zeroFill(plain);
        } else {
          plain.fillRange(0, plain.length, 0);
        }
      }
      secretKeyData.destroy();
      zeroFill(kekCopy);
    }
  }

  /// Encrypts [plaintext] with [dek] using AES-256-GCM inside `Isolate.run`
  /// via [TransferableTypedData] (`CRV-002`, `CRV-003`).
  ///
  /// When [aad] is supplied, writes version byte `2` (`PIQ1 v2`) bound to
  /// [aad]; otherwise writes legacy version byte `1` (`PIQ1 v1`).
  static Future<Uint8List> encryptBytesInIsolate(
    Uint8List plaintext,
    Uint8List dek, {
    Uint8List? aad,
  }) async {
    _requireLength(dek, dekLengthBytes, 'dek');
    if (aad != null && aad.isEmpty) {
      throw ArgumentError.value(aad, 'aad', 'AAD must be null or non-empty.');
    }
    final int version = aad != null ? blobVersionV2 : blobVersionV1;
    final Uint8List plainCopy = Uint8List.fromList(plaintext);
    final Uint8List dekCopy = Uint8List.fromList(dek);
    final Uint8List? aadCopy = aad == null ? null : Uint8List.fromList(aad);
    final TransferableTypedData plainXfer;
    final TransferableTypedData dekXfer;
    final TransferableTypedData? aadXfer;
    try {
      plainXfer = TransferableTypedData.fromList(<Uint8List>[plainCopy]);
      dekXfer = TransferableTypedData.fromList(<Uint8List>[dekCopy]);
      aadXfer = aadCopy == null
          ? null
          : TransferableTypedData.fromList(<Uint8List>[aadCopy]);
    } finally {
      zeroFill(plainCopy);
      zeroFill(dekCopy);
      if (aadCopy != null) {
        zeroFill(aadCopy);
      }
    }

    return Isolate.run<Uint8List>(() async {
      final Uint8List isoPlain = plainXfer.materialize().asUint8List();
      final Uint8List isoDek = dekXfer.materialize().asUint8List();
      final Uint8List? isoAad = aadXfer?.materialize().asUint8List();
      final SecretKeyData secretKeyData = SecretKeyData(isoDek);
      final Uint8List nonce = _secureRandomBytes(nonceLengthBytes);
      try {
        final AesGcm cipher = AesGcm.with256bits();
        final SecretBox box = await cipher.encrypt(
          isoPlain,
          secretKey: secretKeyData,
          nonce: nonce,
          aad: isoAad ?? const <int>[],
        );
        final Uint8List out = Uint8List(_blobHeaderLength + box.cipherText.length);
        int offset = 0;
        out.setRange(offset, offset + blobMagic.length, blobMagic);
        offset += blobMagic.length;
        out[offset++] = version;
        out.setRange(offset, offset + nonceLengthBytes, box.nonce);
        offset += nonceLengthBytes;
        out.setRange(offset, offset + macLengthBytes, box.mac.bytes);
        offset += macLengthBytes;
        out.setRange(offset, out.length, box.cipherText);
        return out;
      } finally {
        secretKeyData.destroy();
        zeroFill(isoDek);
        zeroFill(isoPlain);
        zeroFill(nonce);
        if (isoAad != null) {
          zeroFill(isoAad);
        }
      }
    });
  }

  /// Decrypts a `"PIQ1"` envelope [blob] with [dek] inside `Isolate.run` via
  /// [TransferableTypedData] (`CRV-002`, `CRV-003`).
  ///
  /// - `version == 1`: accepts legacy v4.1.0 pre-AAD blob read-only.
  /// - `version == 2`: strictly requires non-empty [aad] matching encryption.
  static Future<Uint8List> decryptBytesInIsolate(
    Uint8List blob,
    Uint8List dek, {
    Uint8List? aad,
  }) async {
    _requireLength(dek, dekLengthBytes, 'dek');
    final Uint8List blobCopy = Uint8List.fromList(blob);
    final Uint8List dekCopy = Uint8List.fromList(dek);
    final Uint8List? aadCopy = aad == null ? null : Uint8List.fromList(aad);
    final TransferableTypedData blobXfer;
    final TransferableTypedData dekXfer;
    final TransferableTypedData? aadXfer;
    try {
      blobXfer = TransferableTypedData.fromList(<Uint8List>[blobCopy]);
      dekXfer = TransferableTypedData.fromList(<Uint8List>[dekCopy]);
      aadXfer = aadCopy == null
          ? null
          : TransferableTypedData.fromList(<Uint8List>[aadCopy]);
    } finally {
      zeroFill(blobCopy);
      zeroFill(dekCopy);
      if (aadCopy != null) {
        zeroFill(aadCopy);
      }
    }

    final TransferableTypedData plainXfer =
        await Isolate.run<TransferableTypedData>(() async {
      final Uint8List isoBlob = blobXfer.materialize().asUint8List();
      final Uint8List isoDek = dekXfer.materialize().asUint8List();
      final Uint8List? isoAad = aadXfer?.materialize().asUint8List();
      final SecretKeyData secretKeyData = SecretKeyData(isoDek);
      List<int>? plain;
      Uint8List? plainOut;
      try {
        if (isoBlob.length < _blobHeaderLength) {
          throw const FormatException('Encrypted payload is truncated.');
        }
        for (int i = 0; i < blobMagic.length; i++) {
          if (isoBlob[i] != blobMagic[i]) {
            throw const FormatException('Invalid encrypted payload magic.');
          }
        }
        final int version = isoBlob[blobMagic.length];
        if (version != blobVersionV1 && version != blobVersionV2) {
          throw FormatException(
            'Unsupported encrypted payload version: $version',
          );
        }
        if (version == blobVersionV2 && (isoAad == null || isoAad.isEmpty)) {
          throw const FormatException(
            'Encrypted payload v2 requires non-empty AAD.',
          );
        }

        final int nonceStart = blobMagic.length + 1;
        final int macStart = nonceStart + nonceLengthBytes;
        final int cipherStart = macStart + macLengthBytes;
        final Uint8List nonce = isoBlob.sublist(nonceStart, macStart);
        final Uint8List macBytes = isoBlob.sublist(macStart, cipherStart);
        final Uint8List cipherText = isoBlob.sublist(cipherStart);

        final AesGcm cipher = AesGcm.with256bits();
        final SecretBox box = SecretBox(
          cipherText,
          nonce: nonce,
          mac: Mac(macBytes),
        );
        try {
          plain = await cipher.decrypt(
            box,
            secretKey: secretKeyData,
            aad: version == blobVersionV2
                ? (isoAad ?? const <int>[])
                : const <int>[],
          );
          plainOut = Uint8List.fromList(plain);
          return TransferableTypedData.fromList(<Uint8List>[plainOut]);
        } on SecretBoxAuthenticationError {
          throw const FormatException(
            'Encrypted payload authentication failed.',
          );
        }
      } finally {
        if (plain != null) {
          if (plain is Uint8List) {
            zeroFill(plain);
          } else {
            plain.fillRange(0, plain.length, 0);
          }
        }
        if (plainOut != null) {
          zeroFill(plainOut);
        }
        secretKeyData.destroy();
        zeroFill(isoDek);
        zeroFill(isoBlob);
        if (isoAad != null) {
          zeroFill(isoAad);
        }
      }
    });

    return plainXfer.materialize().asUint8List();
  }

  /// Decodes UTF-8 and validates an 8 MiB import payload via [ImportBodyGate]
  /// inside `Isolate.run`, transferring via [TransferableTypedData] and zeroing
  /// both caller and worker copies (`CRV-003`).
  static Future<ParsedImportBody> parseImportPayloadInIsolate(
    Uint8List rawBytes,
  ) async {
    final Uint8List bytesCopy = Uint8List.fromList(rawBytes);
    final TransferableTypedData xfer;
    try {
      xfer = TransferableTypedData.fromList(<Uint8List>[bytesCopy]);
    } finally {
      zeroFill(bytesCopy);
    }
    return Isolate.run<ParsedImportBody>(() {
      final Uint8List isoBytes = xfer.materialize().asUint8List();
      try {
        return ImportBodyGate.parseBytes(isoBytes);
      } finally {
        zeroFill(isoBytes);
      }
    });
  }

  static void _addUint32Be(BytesBuilder builder, int value) {
    builder.addByte((value >>> 24) & 0xff);
    builder.addByte((value >>> 16) & 0xff);
    builder.addByte((value >>> 8) & 0xff);
    builder.addByte(value & 0xff);
  }

  static void _addUint64Be(BytesBuilder builder, int value) {
    final int hi = (value ~/ 0x100000000) & 0xffffffff;
    final int lo = value & 0xffffffff;
    _addUint32Be(builder, hi);
    _addUint32Be(builder, lo);
  }

  static void _addLengthPrefixedBytes(BytesBuilder builder, List<int> bytes) {
    _addUint32Be(builder, bytes.length);
    builder.add(bytes);
  }

  static void _addLengthPrefixedUtf8(BytesBuilder builder, String text) {
    final List<int> encoded = utf8.encode(text);
    _addLengthPrefixedBytes(builder, encoded);
  }

  static void _addLengthPrefixedNullableUtf8(
    BytesBuilder builder,
    String? text,
  ) {
    if (text == null) {
      builder.addByte(0);
      return;
    }
    builder.addByte(1);
    _addLengthPrefixedUtf8(builder, text);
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
