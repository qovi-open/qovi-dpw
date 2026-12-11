// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Marc Gandar
// FILEVER ch4_qovi_app_test.dart · 2026-11-30 · lot 34b
// Le composant qovi_app parle CH4 avec fid_cmp G1 ; DpW parlait avec son g1.dart
// (vecteurs fixes de ch4_g1_test.dart). Ce test prouve que les deux donnent le
// MEME format : meme empreinte (kid), meme cle, enveloppes lisibles dans les
// deux sens. Sinon DpW 3.8.0 ne recevrait jamais le GO.
import 'dart:convert';

import 'package:fid_cmp/fid_cmp.dart' show G1;
import 'package:flutter_test/flutter_test.dart';
import 'package:qfa_dpw/core/alone.dart';
import 'package:qfa_dpw/core/g1.dart';

void main() {
  const nap = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

  test('meme kid et meme cle CH4', () {
    expect(G1.ch4Kid(nap), ch4Kid(nap));
    expect(G1.key(nap, G1.lblCh4), equals(g1Key(nap, kG1Ch4)));
  });

  test('enveloppes croisees DpW <-> fid_cmp', () {
    final k = g1Key(nap, kG1Ch4);
    final kid = ch4Kid(nap);
    // trame app (DpW) lue par fid_cmp
    final t1 = ch4First(k, kid).substring(kid.length);
    expect(jsonDecode(G1.open(k, 'ch4q|$kid', t1)!), {'g': {}, 'c': {'i': 1}});
    // reponse serveur scellee par fid_cmp lue par DpW
    final r = G1.seal(k, 'ch4r|$kid', '{"Tip":{"r":2}}');
    expect(ch4Open(k, kid, r), '{"Tip":{"r":2}}');
  });
}
