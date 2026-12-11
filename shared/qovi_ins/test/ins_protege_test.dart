// SPDX-License-Identifier: MPL-2.0
// Copyright (C) 2026 Marc Gandar
// FILEVER ins_protege_test.dart · 2026-11-30 · qovi_ins 0.2.0 (DpW lot 34)
// ProtegeStore avec une protection factice (XOR) : aller-retour, valeur non
// protegee vue comme absente, SoftVault « systeme » qui signe et verifie.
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

Uint8List _xor(Uint8List b) => Uint8List.fromList([for (final x in b) x ^ 0x5a]);

void main() {
  test('aller-retour et absence du clair', () async {
    final mem = MemStore();
    final s = ProtegeStore(mem, _xor, _xor);
    await s.set('a', 'secret-1');
    expect(mem.m['a']!.startsWith('p1:'), isTrue);
    expect(mem.m['a']!.contains('secret-1'), isFalse);
    expect(await s.get('a'), 'secret-1');
    await s.set('a', null);
    expect(mem.m.containsKey('a'), isFalse);
  });

  test('valeur non protegee = absente', () async {
    final mem = MemStore()..m['a'] = 'en-clair';
    expect(await ProtegeStore(mem, _xor, _xor).get('a'), isNull);
  });

  test('dechiffrement impossible = absente', () async {
    final mem = MemStore()..m['a'] = 'p1:AAAA';
    Uint8List ko(Uint8List _) => throw StateError('refus');
    expect(await ProtegeStore(mem, _xor, ko).get('a'), isNull);
  });

  test('SoftVault systeme : signature verifiable', () async {
    final v = SoftVault(ProtegeStore(MemStore(), _xor, _xor), niveau: 'systeme');
    expect(v.niveau, 'systeme');
    final pub = await v.create('qins-test');
    final sig = await v.sign('qins-test', 'QINS1|x');
    expect(
        InsCrypto.verify(InsCrypto.unb64u(pub), Uint8List.fromList(utf8.encode('QINS1|x')), InsCrypto.unb64u(sig)),
        isTrue);
  });
}
