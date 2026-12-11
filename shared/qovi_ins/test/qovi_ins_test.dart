// SPDX-License-Identifier: MPL-2.0
// Copyright (C) 2026 Marc Gandar
// FILEVER qovi_ins_test.dart · 2026-11-30 · qovi_ins 0.1.0 (TLP.43)
// Vecteurs fixes calcules par une implementation independante (Python
// cryptography 50) : signature, ECDH et remise chiffree de Ch5.U (§5).
import 'dart:convert';
import 'dart:typed_data';

import 'package:qovi_ins/qovi_ins.dart';
import 'package:test/test.dart';

class MemStore implements InsStore {
  final Map<String, String> m = {};
  @override
  Future<String?> get(String k) async => m[k];
  @override
  Future<void> set(String k, String? v) async {
    if (v == null) {
      m.remove(k);
    } else {
      m[k] = v;
    }
  }
}

const dIns = 'Hy49TFtqeYgfLj1MW2p5iB8uPUxbanmIHy49TFtqeYg';
const pubIns = 'BL18c7iLLptM7aYgIrLai-Exk6W1btwm5994QuJM0LXrBgWtp72oOsaiuA1-MUBA-kf_Frg7rIXO2wFEUbt85xo';
const ePub = 'BBYLBhUVnrvff9SxGU1CsphsayzMrXmVIbizJikrZBmzk6IOEkrSpW7Op0-NroTY2R0PWsSjPyISJtFoHNElUso';
const sigRaw = 'E217uD_sO_U_-Hgw0QkDzGH-JGONSfVJjubKTet3POehIMbhZxVRH4wtQycAsa5vZazPuEU87Zu5tZA1uMhsNQ';
const sigDer = 'MEUCIBNte7g_7Dv1P_h4MNEJA8xh_iRjjUn1SY7myk3rdzznAiEAoSDG4WcVUR-MLUMnALGub2Wsz7hFPO2bubWQNbjIbDU';
const zHex = 'be678b7151dc2f7e3f1e95bc9b96eaad4de863ab10572bd14ef7fbdf00dc7e49';
const xCh5 =
    'AAECAwQFBgcICQoLtufIKLG4ga3JSUc8JXe3zw_xqq1FH1BALYNJ_0-hzE7IQxKEJtpP_KSCEqLJGK6odtQodHROtfkxjFE2T_N5FjCNKMUeIXKBKbEV8wj2UVo';
const ch5 = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa0123456789abcdef0123456789abcdef';
const gu = '0123456789abcdef0123456789abcdef';
const u = 'fedcba9876543210fedcba9876543210';
const msg =
    'QINS1|0123456789abcdef0123456789abcdef|K|S|marc.mgr@gtw.qovi.ch|2026-11-30T11:05:00Z|00112233445566778899aabbccddeeff';

Uint8List b(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  test('cle publique d\'un prive connu', () {
    expect(InsCrypto.b64u(InsCrypto.pubOf(InsCrypto.unb64u(dIns))), pubIns);
  });

  test('signature : vecteur externe verifie, DER -> r||s, ma signature verifiee', () {
    expect(InsCrypto.verify(InsCrypto.unb64u(pubIns), b(msg), InsCrypto.unb64u(sigRaw)), isTrue);
    expect(InsCrypto.b64u(InsCrypto.derToRaw(InsCrypto.unb64u(sigDer))), sigRaw);
    final mine = InsCrypto.sign(InsCrypto.unb64u(dIns), b(msg));
    expect(mine.length, 64);
    expect(InsCrypto.verify(InsCrypto.unb64u(pubIns), b(msg), mine), isTrue);
    expect(InsCrypto.verify(InsCrypto.unb64u(pubIns), b('$msg.'), mine), isFalse);
  });

  test('point hors courbe refuse', () {
    final p = InsCrypto.unb64u(pubIns);
    p[64] ^= 1;
    expect(() => InsCrypto.pubKey(p), throwsFormatException);
  });

  test('ECDH : x brut identique au vecteur externe', () {
    expect(InsCrypto.hex(InsCrypto.ecdh(InsCrypto.unb64u(dIns), InsCrypto.unb64u(ePub))), zHex);
  });

  test('HKDF-SHA256 : RFC 5869 cas 1', () {
    final okm = InsCrypto.hkdf(Uint8List.fromList(List.filled(22, 0x0b)), Uint8List.fromList(List.generate(13, (i) => i)),
        Uint8List.fromList(List.generate(10, (i) => 0xf0 + i)), 42);
    expect(InsCrypto.hex(okm),
        '3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865');
  });

  test('Ch5 : remise chiffree du vecteur externe -> Ch5.U ; alteree -> null', () async {
    final st = MemStore();
    const site = 'adc3e7e75591a49058810dae53b8a36e7cb59c2f42ad75899a3ae061cce7cfcb';
    const mail = 'Marc.Mgr@gtw.qovi.ch ';
    st.m['k.${insAlias(site, mail)}'] = dIns;
    final c = InsClient(vault: SoftVault(st), store: st, app: 'GtWc', label: 'S24');
    expect(await c.ouvreCh5(site, mail, gu, {'Ins': {'u': u}, 'Ch5': {'E': ePub, 'X': xCh5}}), ch5);
    expect(await c.ouvreCh5(site, mail, gu, {'Ins': {'u': u.replaceFirst('f', 'e')}, 'Ch5': {'E': ePub, 'X': xCh5}}),
        isNull);
    expect(await c.ouvreCh5(site, mail, 'x$gu', {'Ins': {'u': u}, 'Ch5': {'E': ePub, 'X': xCh5}}), isNull);
    expect(await c.ouvreCh5(site, mail, gu, {'Ch5': {'U': ch5}}), isNull);
  });

  test('alias par couple site x adresse (casse et espaces ignores)', () {
    expect(insAlias('ABC', ' Marc@X.ch'), insAlias('abc', 'marc@x.ch'));
    expect(insAlias('abc', 'marc@x.ch'), isNot(insAlias('abd', 'marc@x.ch')));
    expect(RegExp(r'^qins-[0-9a-f]{16}$').hasMatch(insAlias('abc', 'm@x.ch')), isTrue);
  });

  test('InsNew puis Ins : chaines signees verifiables, insU retenu, oubli', () async {
    final st = MemStore();
    final c = InsClient(
        vault: SoftVault(st), store: st, app: 'GtWc', label: 'S24|de Marc', now: () => DateTime.utc(2026, 11, 30, 11, 5));
    const site = 'S', mail = 'Marc.Mgr@gtw.qovi.ch';
    final n1 = await c.champ(gu: gu, keyU: 'K', sitePub: site, email: mail);
    final a = n1['InsNew'] as Map;
    expect(a['Lbl'], 'S24 de Marc');
    expect(a['Alg'], 'P256');
    expect(a['t'], '2026-11-30T11:05:00Z');
    final add = insChaineAdd(gu, 'K', site, mail, a['App'] as String, a['Lbl'] as String, a['Pub'] as String,
        a['t'] as String, a['n'] as String);
    expect(add.split('|')[4], 'marc.mgr@gtw.qovi.ch');
    expect(InsCrypto.verify(InsCrypto.unb64u(a['Pub'] as String), b(add), InsCrypto.unb64u(a['s'] as String)), isTrue);
    // Ko ins-attente ou Go : a.Ins.u retenu -> la demande suivante part en Ins.
    await c.retiens(site, mail, {'Ins': {'u': u}});
    expect(await c.insU(site, mail), u);
    final n2 = await c.champ(gu: gu, keyU: 'K', sitePub: site, email: mail);
    final i = n2['Ins'] as Map;
    expect(i['u'], u);
    final ch = insChaine(gu, 'K', site, mail, i['t'] as String, i['n'] as String);
    expect(InsCrypto.verify(InsCrypto.unb64u(a['Pub'] as String), b(ch), InsCrypto.unb64u(i['s'] as String)), isTrue);
    expect(i['n'], isNot(a['n']));
    await c.oublie(site, mail);
    expect(await c.insU(site, mail), isNull);
    expect((await c.champ(gu: gu, keyU: 'K', sitePub: site, email: mail)).containsKey('InsNew'), isTrue);
  });

  test('conduite selon le refus', () {
    expect(insSuite('ins-revoquee'), InsSuite.reenregistrer);
    expect(insSuite('app-non-enregistree'), InsSuite.reenregistrer);
    expect(insSuite('ins-attente'), InsSuite.attente);
    expect(insSuite('ins-temps'), InsSuite.erreur);
    expect(insSuite('vote-ko'), InsSuite.autre);
  });
}
