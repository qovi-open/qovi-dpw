// SPDX-License-Identifier: MPL-2.0
// Copyright (C) 2026 Marc Gandar
// FILEVER ins_proto.dart · 2026-11-30 · qovi_ins 0.1.0 (TLP.43, contrat v1)
// Protocole cote app :
//   - alias de la paire = couple (identifiant public du site, adresse) ;
//   - champ `c.InsNew` (1re connexion = enregistrement) ou `c.Ins` du
//     SiT_1_Edr, signes ;
//   - dechiffrement de `a.Ch5` {E, X} remis par CH4 -> Ch5.U ;
//   - conduite a tenir selon le code de refus (§6 du contrat).
import 'dart:convert';
import 'dart:typed_data';

import 'ins_crypto.dart';
import 'ins_vault.dart';

/// Que faire apres un refus du PuB (§6).
enum InsSuite {
  /// Effacer la cle, puis PROPOSER un nouvel enregistrement (jamais en boucle).
  reenregistrer,

  /// Ecran « en attente de l'administrateur du site », « Réessayer » manuel.
  attente,

  /// Erreur affichee ; pour ins-temps, rappeler de verifier l'heure.
  erreur,

  /// Code inconnu de ce module : traitement habituel de l'app.
  autre,
}

InsSuite insSuite(String code) => switch (code) {
      'ins-inconnue' || 'ins-revoquee' || 'ins-expiree' || 'ins-autre' || 'app-non-enregistree' =>
        InsSuite.reenregistrer,
      'ins-attente' => InsSuite.attente,
      'ins-sig' || 'ins-temps' || 'ins-rejeu' || 'ins-champ' || 'ins-double' => InsSuite.erreur,
      _ => InsSuite.autre,
    };

/// « 2026-11-30T11:05:00Z » (seconde, UTC).
String insT(DateTime d) {
  final u = d.toUtc();
  String p(int v, [int n = 2]) => v.toString().padLeft(n, '0');
  return '${p(u.year, 4)}-${p(u.month)}-${p(u.day)}T${p(u.hour)}:${p(u.minute)}:${p(u.second)}Z';
}

String insNonce() => InsCrypto.hex(InsCrypto.rnd(16));

String _adr(String e) => e.trim().toLowerCase();

/// Alias de la paire : `qins-` + 16 hexa de SHA-256(« sitePub|adresse »).
String insAlias(String sitePub, String email) =>
    'qins-${InsCrypto.hex(InsCrypto.sha256(utf8.encode('${sitePub.toLowerCase()}|${_adr(email)}'))).substring(0, 16)}';

/// Libelle libre (App, Lbl) : 1 a 40 caracteres, sans « | » ni controle.
String insLibre(String s) {
  var t = s.replaceAll(RegExp(r'[|\x00-\x1f\x7f]'), ' ').trim();
  if (t.length > 40) t = t.substring(0, 40).trim();
  return t.isEmpty ? '?' : t;
}

String insChaineAdd(String gu, String keyU, String sitePub, String email, String app, String lbl, String pub,
        String t, String n) =>
    'QINS1-ADD|$gu|$keyU|$sitePub|${_adr(email)}|$app|$lbl|$pub|$t|$n';

String insChaine(String gu, String keyU, String sitePub, String email, String t, String n) =>
    'QINS1|$gu|$keyU|$sitePub|${_adr(email)}|$t|$n';

/// Client d'installation d'une app.
class InsClient {
  InsClient({required this.vault, required this.store, required this.app, required this.label, DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final InsVault vault;
  final InsStore store;
  final String app;
  final String label;
  final DateTime Function() _now;

  static final RegExp _u32 = RegExp(r'^[0-9a-f]{32}$');

  Future<String?> insU(String sitePub, String email) async {
    final u = await store.get('u.${insAlias(sitePub, email)}');
    return u != null && _u32.hasMatch(u) ? u : null;
  }

  /// Champ a fusionner dans `c` du SiT_1_Edr : {"Ins": …} si l'installation
  /// est connue, sinon {"InsNew": …} (une paire neuve est creee au besoin).
  Future<Map<String, Object>> champ(
      {required String gu, required String keyU, required String sitePub, required String email}) async {
    final alias = insAlias(sitePub, email);
    final t = insT(_now());
    final n = insNonce();
    final u = await insU(sitePub, email);
    if (u != null && await vault.pub(alias) != null) {
      final s = await vault.sign(alias, insChaine(gu, keyU, sitePub, email, t, n));
      return {
        'Ins': {'u': u, 't': t, 'n': n, 's': s}
      };
    }
    final pub = await vault.pub(alias) ?? await vault.create(alias);
    final a = insLibre(app), l = insLibre(label);
    final s = await vault.sign(alias, insChaineAdd(gu, keyU, sitePub, email, a, l, pub, t, n));
    return {
      'InsNew': {'App': a, 'Lbl': l, 'Pub': pub, 'Alg': 'P256', 't': t, 'n': n, 's': s}
    };
  }

  /// Range `a.Ins.u` recu par CH4 (Go, ou Ko `ins-attente`).
  Future<void> retiens(String sitePub, String email, Map a) async {
    final ins = a['Ins'];
    final u = ins is Map ? ins['u'] : null;
    if (u is String && _u32.hasMatch(u)) await store.set('u.${insAlias(sitePub, email)}', u);
  }

  /// Ch5.U (64 hexa) depuis `a.Ch5` {E, X} ; null si absent ou indechiffrable
  /// (l'app n'ouvre alors PAS CH5).
  Future<String?> ouvreCh5(String sitePub, String email, String gu, Map a) async {
    final c5 = a['Ch5'], ins = a['Ins'];
    final e = c5 is Map ? c5['E'] : null, x = c5 is Map ? c5['X'] : null;
    final u = ins is Map ? ins['u'] : null;
    if (e is! String || x is! String || u is! String || !_u32.hasMatch(u)) return null;
    try {
      final z = await vault.ecdh(insAlias(sitePub, email), e);
      final k = InsCrypto.hkdf(z, _b('QINS1-CH5|$gu'), _b('QINS1-CH5-K'), 32);
      final clr = InsCrypto.gcmOpen(k, InsCrypto.unb64u(x), _b('QINS1-CH5|$gu|$u'));
      if (clr == null) return null;
      final ch5 = utf8.decode(clr, allowMalformed: true).toLowerCase();
      return RegExp(r'^[0-9a-f]{64}$').hasMatch(ch5) ? ch5 : null;
    } catch (_) {
      return null;
    }
  }

  /// Oublie l'installation (cle + insU) pour ce couple site × adresse.
  Future<void> oublie(String sitePub, String email) async {
    final alias = insAlias(sitePub, email);
    await vault.erase(alias);
    await store.set('u.$alias', null);
  }

  static Uint8List _b(String s) => Uint8List.fromList(utf8.encode(s));
}
