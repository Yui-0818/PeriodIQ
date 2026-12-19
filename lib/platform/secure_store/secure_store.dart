// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:flutter/services.dart';

/// Platform-isolated contract for OS-backed encrypted secret blob storage.
///
/// Used exclusively to hold the wrapped or OS-protected DEK copy when
/// no-passphrase view is explicitly enabled by the user.
abstract interface class SecureStore {
  Future<void> writeBytes(String key, Uint8List bytes);

  Future<Uint8List?> readBytes(String key);

  Future<void> delete(String key);

  Future<void> deleteAll();
}

/// Native [SecureStore] backed by a Flutter [MethodChannel] (`AndroidKeyStore`
/// AES-GCM on Android; Win32 DPAPI on Windows).
final class MethodChannelSecureStore implements SecureStore {
  MethodChannelSecureStore({MethodChannel? channel})
      : _channel = channel ?? _defaultChannel;

  static const String channelName = 'io.github.yui0818.periodiq/secure_store';

  static const MethodChannel _defaultChannel = MethodChannel(channelName);

  final MethodChannel _channel;

  @override
  Future<void> writeBytes(String key, Uint8List bytes) async {
    _validateKey(key);
    await _channel.invokeMethod<void>(
      'writeBytes',
      <String, Object?>{
        'key': key,
        'bytes': Uint8List.fromList(bytes),
      },
    );
  }

  @override
  Future<Uint8List?> readBytes(String key) async {
    _validateKey(key);
    final Uint8List? result = await _channel.invokeMethod<Uint8List>(
      'readBytes',
      <String, Object?>{'key': key},
    );
    if (result == null) {
      return null;
    }
    return Uint8List.fromList(result);
  }

  @override
  Future<void> delete(String key) async {
    _validateKey(key);
    await _channel.invokeMethod<void>(
      'delete',
      <String, Object?>{'key': key},
    );
  }

  @override
  Future<void> deleteAll() async {
    await _channel.invokeMethod<void>('deleteAll');
  }

  static void _validateKey(String key) {
    if (key.trim().isEmpty) {
      throw ArgumentError.value(key, 'key', 'SecureStore key must not be empty.');
    }
  }
}

/// Headless in-memory [SecureStore] for unit and integration tests.
///
/// Defensively copies byte buffers on read/write and zeroes stored buffers on
/// overwrite, [delete], and [deleteAll].
final class MemorySecureStore implements SecureStore {
  final Map<String, Uint8List> _entries = <String, Uint8List>{};

  @override
  Future<void> writeBytes(String key, Uint8List bytes) async {
    if (key.trim().isEmpty) {
      throw ArgumentError.value(key, 'key', 'SecureStore key must not be empty.');
    }
    final Uint8List? previous = _entries.remove(key);
    if (previous != null) {
      _zeroFill(previous);
    }
    _entries[key] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List?> readBytes(String key) async {
    if (key.trim().isEmpty) {
      throw ArgumentError.value(key, 'key', 'SecureStore key must not be empty.');
    }
    final Uint8List? stored = _entries[key];
    if (stored == null) {
      return null;
    }
    return Uint8List.fromList(stored);
  }

  @override
  Future<void> delete(String key) async {
    if (key.trim().isEmpty) {
      throw ArgumentError.value(key, 'key', 'SecureStore key must not be empty.');
    }
    final Uint8List? existing = _entries.remove(key);
    if (existing != null) {
      _zeroFill(existing);
    }
  }

  @override
  Future<void> deleteAll() async {
    for (final Uint8List buffer in _entries.values) {
      _zeroFill(buffer);
    }
    _entries.clear();
  }

  static void _zeroFill(Uint8List buffer) {
    buffer.fillRange(0, buffer.length, 0);
  }
}
