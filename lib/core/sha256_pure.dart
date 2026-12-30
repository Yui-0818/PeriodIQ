// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:typed_data';

/// Zero-dependency pure-Dart FIPS 180-4 SHA-256 implementation.
abstract final class Sha256Pure {
  static final Uint32List _k = Uint32List.fromList(<int>[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
    0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
    0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
    0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
    0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ]);

  static int _rotr(int x, int n) => ((x >>> n) | (x << (32 - n))) & 0xffffffff;

  /// Computes the 32-byte SHA-256 digest of [bytes].
  ///
  /// Streams in 64-byte blocks (O(1) working memory) and zeroes internal
  /// working buffers and state registers in a `finally` block (`CRV-015`).
  static Uint8List digest(Uint8List bytes) {
    final len = bytes.length;
    final bitLen = len * 8;
    final block = Uint8List(64);
    final blockView = ByteData.sublistView(block);
    final w = Uint32List(64);

    var h0 = 0x6a09e667;
    var h1 = 0xbb67ae85;
    var h2 = 0x3c6ef372;
    var h3 = 0xa54ff53a;
    var h4 = 0x510e527f;
    var h5 = 0x9b05688c;
    var h6 = 0x1f83d9ab;
    var h7 = 0x5be0cd19;

    void compressBlock(ByteData view, int blockOffset) {
      for (var i = 0; i < 16; i++) {
        w[i] = view.getUint32(blockOffset + i * 4, Endian.big);
      }
      for (var i = 16; i < 64; i++) {
        final s0 = _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
        final s1 = _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
      }

      var a = h0;
      var b = h1;
      var c = h2;
      var d = h3;
      var e = h4;
      var f = h5;
      var g = h6;
      var h = h7;

      for (var i = 0; i < 64; i++) {
        final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
        final ch = (e & f) ^ ((~e & 0xffffffff) & g);
        final temp1 = (h + s1 + ch + _k[i] + w[i]) & 0xffffffff;
        final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final temp2 = (s0 + maj) & 0xffffffff;

        h = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xffffffff;
      }

      h0 = (h0 + a) & 0xffffffff;
      h1 = (h1 + b) & 0xffffffff;
      h2 = (h2 + c) & 0xffffffff;
      h3 = (h3 + d) & 0xffffffff;
      h4 = (h4 + e) & 0xffffffff;
      h5 = (h5 + f) & 0xffffffff;
      h6 = (h6 + g) & 0xffffffff;
      h7 = (h7 + h) & 0xffffffff;

      a = 0;
      b = 0;
      c = 0;
      d = 0;
      e = 0;
      f = 0;
      g = 0;
      h = 0;
    }

    try {
      final fullBlocksEnd = (len ~/ 64) * 64;
      for (var offset = 0; offset < fullBlocksEnd; offset += 64) {
        block.setRange(0, 64, bytes, offset);
        compressBlock(blockView, 0);
      }

      final rem = len - fullBlocksEnd;
      block.fillRange(0, 64, 0);
      if (rem > 0) {
        block.setRange(0, rem, bytes, fullBlocksEnd);
      }
      block[rem] = 0x80;
      if (rem >= 56) {
        compressBlock(blockView, 0);
        block.fillRange(0, 64, 0);
      }
      blockView.setUint32(56, (bitLen >>> 32) & 0xffffffff, Endian.big);
      blockView.setUint32(60, bitLen & 0xffffffff, Endian.big);
      compressBlock(blockView, 0);

      final out = Uint8List(32);
      final outView = ByteData.sublistView(out);
      outView.setUint32(0, h0, Endian.big);
      outView.setUint32(4, h1, Endian.big);
      outView.setUint32(8, h2, Endian.big);
      outView.setUint32(12, h3, Endian.big);
      outView.setUint32(16, h4, Endian.big);
      outView.setUint32(20, h5, Endian.big);
      outView.setUint32(24, h6, Endian.big);
      outView.setUint32(28, h7, Endian.big);
      return out;
    } finally {
      block.fillRange(0, block.length, 0);
      w.fillRange(0, w.length, 0);
      h0 = 0;
      h1 = 0;
      h2 = 0;
      h3 = 0;
      h4 = 0;
      h5 = 0;
      h6 = 0;
      h7 = 0;
    }
  }

  /// Computes the lowercase 64-character hexadecimal SHA-256 digest of [bytes].
  static String digestHex(Uint8List bytes) {
    final hash = digest(bytes);
    const hexChars = '0123456789abcdef';
    final buf = StringBuffer();
    try {
      for (var i = 0; i < hash.length; i++) {
        final b = hash[i];
        buf.write(hexChars[(b >>> 4) & 0x0f]);
        buf.write(hexChars[b & 0x0f]);
      }
      return buf.toString();
    } finally {
      hash.fillRange(0, hash.length, 0);
    }
  }

  /// Constant-time comparison of two hexadecimal digest strings (case-insensitive).
  static bool constantTimeHexEquals(String a, String b) {
    final na = a.trim().toLowerCase();
    final nb = b.trim().toLowerCase();
    if (na.length != nb.length) {
      return false;
    }
    var diff = 0;
    for (var i = 0; i < na.length; i++) {
      diff |= na.codeUnitAt(i) ^ nb.codeUnitAt(i);
    }
    return diff == 0;
  }

  /// Computes SHA-256 of [bytes] and compares it in constant time to [expectedHex].
  static bool verifyHexConstantTime(Uint8List bytes, String expectedHex) {
    final expected = expectedHex.trim().toLowerCase();
    if (expected.length != 64) {
      return false;
    }
    final actual = digestHex(bytes);
    return constantTimeHexEquals(actual, expected);
  }
}
