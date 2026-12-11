// SPDX-License-Identifier: MPL-2.0
// Copyright (C) 2026 Marc Gandar
// FILEVER qovi_app_test.dart · 2026-11-30 · qovi_app 0.1.0 (DpW lot 34)
// Parties sans reseau : identifiant de demande, code Tip.c, lecture d'un refus.
import 'package:qovi_app/qovi_app.dart';
import 'package:qovi_ins/qovi_ins.dart';
import 'package:test/test.dart';

void main() {
  test('qoviUuid : UUID v4 en minuscules, jamais deux fois le meme', () {
    final re = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
    final a = qoviUuid(), b = qoviUuid();
    expect(re.hasMatch(a), isTrue);
    expect(a == b, isFalse);
  });

  test('qoviCode : Tip.c lisible seulement', () {
    expect(qoviCode({'Tip': {'r': 1, 'c': 'ins-sig'}}), 'ins-sig');
    expect(qoviCode({'Tip': {'r': 1, 'c': 'INS SIG'}}), isNull);
    expect(qoviCode({'Tip': {'r': 1}}), isNull);
    expect(qoviCode({}), isNull);
  });

  test('QoviRefus : numero, suite et texte sans secret', () {
    final r = QoviRefus(QoviErreur.refus, code: 'ins-attente', tipMap: {
      'r': 1,
      't': [575, '%Waits', '30']
    });
    expect(r.tip, 575);
    expect(r.suite, InsSuite.attente);
    expect(r.toString(), 'QoviRefus(refus ins-attente 575)');
    expect(QoviRefus(QoviErreur.delai).tip, isNull);
  });

  test('qoviAuthUri : ne porte que g.u', () {
    final u = qoviAuthUri('https://tst.qovi.ch', 'abc');
    expect(u.toString(), 'https://tst.qovi.ch/app/auth?act=abc');
  });
}
