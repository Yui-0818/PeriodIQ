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
  static Uint8List digest(Uint8List bytes) {
    final len = bytes.length;
    final bitLen = len * 8;
    // Pad with 0x80, zero bytes, and 64-bit big-endian bit length.
    final padLen = ((56 - ((len + 1) % 64)) + 64) % 64;
    final totalLen = len + 1 + padLen + 8;
    final msg = Uint8List(totalLen);
    msg.setRange(0, len, bytes);
    msg[len] = 0x80;

    final msgView = ByteData.sublistView(msg);
    msgView.setUint32(totalLen - 8, (bitLen >>> 32) & 0xffffffff, Endian.big);
    msgView.setUint32(totalLen - 4, bitLen & 0xffffffff, Endian.big);

    var h0 = 0x6a09e667;
    var h1 = 0xbb67ae85;
    var h2 = 0x3c6ef372;
    var h3 = 0xa54ff53a;
    var h4 = 0x510e527f;
    var h5 = 0x9b05688c;
    var h6 = 0x1f83d9ab;
    var h7 = 0x5be0cd19;

    final w = Uint32List(64);

    for (var offset = 0; offset < totalLen; offset += 64) {
      for (var i = 0; i < 16; i++) {
        w[i] = msgView.getUint32(offset + i * 4, Endian.big);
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
    }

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
  }

  /// Computes the lowercase 64-character hexadecimal SHA-256 digest of [bytes].
  static String digestHex(Uint8List bytes) {
    final hash = digest(bytes);
    const hexChars = '0123456789abcdef';
    final buf = StringBuffer();
    for (var i = 0; i < hash.length; i++) {
      final b = hash[i];
      buf.write(hexChars[(b >>> 4) & 0x0f]);
      buf.write(hexChars[b & 0x0f]);
    }
    return buf.toString();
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
