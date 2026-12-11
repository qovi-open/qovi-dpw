// SPDX-License-Identifier: MPL-2.0
// Copyright (C) 2026 Marc Gandar
// FILEVER ins_crypto.dart · 2026-11-30 · qovi_ins 0.1.0 (TLP.43)
// Briques P-256 en Dart pur (pointycastle) : creation de cle, signature
// ECDSA-SHA256 au format r||s brut, verification, ECDH (x brut), HKDF-SHA256,
// AES-256-GCM. Utilisees par SoftVault (Linux, Android < 31) et pour le
// dechiffrement de Ch5.X sur toutes les plateformes.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

class InsCrypto {
  InsCrypto._();

  static final ECDomainParameters p256 = ECCurve_prime256v1();
  static final Random _rnd = Random.secure();
  static final BigInt _p = BigInt.parse('ffffffff00000001000000000000000000000000ffffffffffffffffffffffff', radix: 16);
  static final BigInt _b = BigInt.parse('5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b', radix: 16);

  static Uint8List rnd(int n) => Uint8List.fromList(List.generate(n, (_) => _rnd.nextInt(256)));

  static SecureRandom _secure() => FortunaRandom()..seed(KeyParameter(rnd(32)));

  // ── base64url sans « = » ──────────────────────────────────────────────
  static String b64u(List<int> b) => base64Url.encode(b).replaceAll('=', '');

  static Uint8List unb64u(String s) {
    if (!RegExp(r'^[A-Za-z0-9_-]*$').hasMatch(s)) throw const FormatException('base64url invalide');
    return Uint8List.fromList(base64Url.decode(base64Url.normalize(s)));
  }

  static String hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  // ── entiers <-> octets (big-endian, longueur fixe) ────────────────────
  static Uint8List i2b(BigInt v, int len) {
    final out = Uint8List(len);
    var x = v;
    for (var i = len - 1; i >= 0; i--) {
      out[i] = (x & BigInt.from(0xff)).toInt();
      x = x >> 8;
    }
    if (x != BigInt.zero) throw const FormatException('entier trop long');
    return out;
  }

  static BigInt b2i(List<int> b) {
    var r = BigInt.zero;
    for (final x in b) {
      r = (r << 8) | BigInt.from(x);
    }
    return r;
  }

  // ── cles ──────────────────────────────────────────────────────────────
  /// Nouvelle paire : (prive d sur 32 octets, public 65 octets 0x04|X|Y).
  static (Uint8List, Uint8List) genKey() {
    final g = ECKeyGenerator()..init(ParametersWithRandom(ECKeyGeneratorParameters(p256), _secure()));
    final kp = g.generateKeyPair();
    final priv = kp.privateKey as ECPrivateKey;
    final pub = kp.publicKey as ECPublicKey;
    return (i2b(priv.d!, 32), Uint8List.fromList(pub.Q!.getEncoded(false)));
  }

  /// Public (65 octets) d'un prive (32 octets).
  static Uint8List pubOf(Uint8List d) => Uint8List.fromList((p256.G * b2i(d))!.getEncoded(false));

  /// Point public 65 octets -> cle ; FormatException si hors courbe.
  static ECPublicKey pubKey(Uint8List pub65) {
    if (pub65.length != 65 || pub65[0] != 4) throw const FormatException('point P-256 invalide');
    // Point SUR la courbe (y^2 = x^3 - 3x + b mod p), controle explicite :
    // un point hors courbe permettrait une attaque par courbe invalide en ECDH.
    final x = b2i(pub65.sublist(1, 33)), y = b2i(pub65.sublist(33, 65));
    if (x >= _p || y >= _p || (y * y - (x * x * x - BigInt.from(3) * x + _b)) % _p != BigInt.zero) {
      throw const FormatException('point P-256 hors courbe');
    }
    final q = p256.curve.decodePoint(pub65);
    if (q == null || q.isInfinity) throw const FormatException('point P-256 invalide');
    return ECPublicKey(q, p256);
  }

  // ── signature ECDSA-SHA256, r||s brut 64 octets ───────────────────────
  static Uint8List sign(Uint8List d, Uint8List msg) {
    final s = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64)) // RFC 6979 (deterministe)
      ..init(true, PrivateKeyParameter<ECPrivateKey>(ECPrivateKey(b2i(d), p256)));
    final sig = s.generateSignature(msg) as ECSignature;
    return Uint8List.fromList([...i2b(sig.r, 32), ...i2b(sig.s, 32)]);
  }

  static bool verify(Uint8List pub65, Uint8List msg, Uint8List rs) {
    if (rs.length != 64) return false;
    try {
      final v = ECDSASigner(SHA256Digest())..init(false, PublicKeyParameter<ECPublicKey>(pubKey(pub65)));
      return v.verifySignature(msg, ECSignature(b2i(rs.sublist(0, 32)), b2i(rs.sublist(32))));
    } catch (_) {
      return false;
    }
  }

  /// Signature DER (Android, Java) -> r||s brut 64 octets.
  static Uint8List derToRaw(Uint8List der) {
    var i = 0;
    int len() {
      var l = der[i++];
      if (l & 0x80 != 0) {
        final n = l & 0x7f;
        l = 0;
        for (var k = 0; k < n; k++) {
          l = (l << 8) | der[i++];
        }
      }
      return l;
    }

    if (der[i++] != 0x30) throw const FormatException('DER invalide');
    len();
    BigInt entier() {
      if (der[i++] != 0x02) throw const FormatException('DER invalide');
      final l = len();
      final v = b2i(der.sublist(i, i + l));
      i += l;
      return v;
    }

    final r = entier(), s = entier();
    return Uint8List.fromList([...i2b(r, 32), ...i2b(s, 32)]);
  }

  // ── ECDH : coordonnee x brute sur 32 octets ───────────────────────────
  static Uint8List ecdh(Uint8List d, Uint8List otherPub65) {
    final a = ECDHBasicAgreement()..init(ECPrivateKey(b2i(d), p256));
    return i2b(a.calculateAgreement(pubKey(otherPub65)), 32);
  }

  // ── HKDF-SHA256 (RFC 5869) ────────────────────────────────────────────
  static Uint8List hkdf(Uint8List ikm, Uint8List salt, Uint8List info, int len) {
    final prk = (HMac(SHA256Digest(), 64)..init(KeyParameter(salt))).process(ikm);
    final out = <int>[];
    var t = Uint8List(0);
    for (var c = 1; out.length < len; c++) {
      final m = HMac(SHA256Digest(), 64)..init(KeyParameter(prk));
      t = m.process(Uint8List.fromList([...t, ...info, c]));
      out.addAll(t);
    }
    return Uint8List.fromList(out.sublist(0, len));
  }

  // ── AES-256-GCM ───────────────────────────────────────────────────────
  /// nonce(12) ‖ chiffre ‖ tag(16).
  static Uint8List gcmSeal(Uint8List k, Uint8List plain, Uint8List aad, {Uint8List? nonce}) {
    final n = nonce ?? rnd(12);
    final c = GCMBlockCipher(AESEngine())..init(true, AEADParameters(KeyParameter(k), 128, n, aad));
    return Uint8List.fromList([...n, ...c.process(plain)]);
  }

  /// null si cle, aad ou contenu faux.
  static Uint8List? gcmOpen(Uint8List k, Uint8List x, Uint8List aad) {
    if (x.length < 12 + 16) return null;
    try {
      final c = GCMBlockCipher(AESEngine())
        ..init(false, AEADParameters(KeyParameter(k), 128, Uint8List.fromList(x.sublist(0, 12)), aad));
      return c.process(Uint8List.fromList(x.sublist(12)));
    } catch (_) {
      return null;
    }
  }

  static Uint8List sha256(List<int> b) => SHA256Digest().process(Uint8List.fromList(b));
}
