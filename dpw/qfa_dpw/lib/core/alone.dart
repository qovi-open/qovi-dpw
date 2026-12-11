// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Marc Gandar
// FILEVER alone.dart · 2026-11-30 · lot 34b (fonctions CH4 gardees pour les vecteurs de test ; lot 34 : connexion par qovi_app, demande signee)
// Parcours d'ouverture du trousseau.
//   1-2. Connexion a Qovi jusqu'au GO : composant commun shared/qovi_app
//        (MPL-2.0, meme code que le GtWc) : POST app (plus jamais ?P=), cle
//        Alone + cle PUBLIQUE du site, champ c.InsNew / c.Ins signe par la cle
//        de CETTE installation (shared/qovi_ins : Keystore sur Android 12+,
//        DPAPI sous Windows, trousseau de session ou fichier 0600 sous Linux),
//        attente du GO sur CH4, bascule vers Qovi apres la demande de vote
//        (Android, lots 10-12), fermeture de CH4 au retour au premier plan
//        (lot 11), Go chiffre pour l'installation, refus §6 (Tip.c).
//        DpW ne garde ici que ses textes et le branchement Flutter (lien
//        vers Qovi, retour au premier plan).
//   3.   CH5  TLS <dpwHost>:6999, Act + G1(x) (AES-256-GCM, cle derivee de
//        Ch5.U, lot 3a) -> cle du trousseau.
// SECURITE : la cle du trousseau (SoK.U) et Ch5.U ne sont jamais journalisees
// ni affichees ; seuls des messages generiques remontent a l'ecran. Le lien
// vers Qovi ne porte que g.u (identifiant de transaction, pas un secret).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fid_cmp/fid_cmp.dart' show ChFraming;
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:qovi_app/qovi_app.dart';
import 'package:qovi_ins/qovi_ins.dart' show InsClient;
import 'package:url_launcher/url_launcher.dart';

import '../env.dart';
import '../txt.dart';
import 'g1.dart';

export 'package:qovi_app/qovi_app.dart' show qoviAuthUri;

/// Raison affichee sur le mobile pendant le vote.
const String kDpwRaison = 'Ouverture du trousseau DpW';

// ── CH4 « G1 » (format publie par TLP le 02.11) ──────────────────────────
// Lot 34 : la connexion passe par qovi_app (fid_cmp G1). Ces fonctions restent
// pour les VECTEURS FIXES de test/ch4_g1_test.dart, et test/ch4_qovi_app_test.dart
// verifie que fid_cmp G1 donne exactement le meme format (kid, cle, enveloppe).
const String kG1Ch4 = 'qovi-ch4-gcm';
const String _kCh4Kid = 'qovi-ch4-kid';

/// Empreinte de la transaction (32 hexa) : remplace la cle Prv_NaP en clair.
String ch4Kid(String nap) => g1Key(nap, _kCh4Kid)
    .sublist(0, 16)
    .map((b) => b.toRadixString(16).padLeft(2, '0'))
    .join();

/// 1re trame d'une connexion CH4 : kid + G1(i:1).
String ch4First(Uint8List k, String kid, {Uint8List? nonce}) =>
    kid + g1Seal(k, 'ch4q|$kid', jsonEncode({'g': {}, 'c': {'i': 1}}), nonce: nonce);

/// Trame suivante (vote demande) : G1(i:2).
String ch4Vote(Uint8List k, String kid) => g1Seal(k, 'ch4q|$kid', jsonEncode({'g': {}, 'c': {'i': 2}}));

/// Reponse du serveur ; null si pas G1, mauvaise cle ou message altere.
String? ch4Open(Uint8List k, String kid, String env) => g1Open(k, 'ch4r|$kid', env);

class AloneError implements Exception {
  AloneError(this.msg, {this.tip});
  final String msg;

  /// Lot 28 : numero du refus de Qovi (Tip.t[0], ex. 575), null sinon.
  final int? tip;
  @override
  String toString() => msg;
}

typedef StepCb = void Function(String msg);

class AloneClient {
  AloneClient(this.cfg, this.mobU, {this.ins});

  final EnvCfg cfg;

  /// UID permanent du poste (64 hexa), tire au premier lancement. Pas un secret.
  final String mobU;

  /// Lot 34 : cle de cette installation (null = demande non signee).
  final InsClient? ins;

  static const Duration _delai = Duration(seconds: 10);
  QoviApp? _q;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    _q?.annule();
  }

  static bool get _mobile => Platform.isAndroid || Platform.isIOS;

  /// Renvoie la cle du trousseau (64 hexa). [share] = SoK.b (cle partagee par
  /// les postes du compte), oui par defaut.
  /// Lot 30 : [preset] impose l'identifiant de la demande (g.u), quand le lien
  /// d'aller vers Qovi a deja ete ouvert avec lui (bouton du refus 575).
  Future<String> run(String email, StepCb step, {bool share = true, String? preset}) async {
    if (!cfg.ready) throw AloneError(T.envNotReady(cfg.label));
    // Lot 11 : retour au premier plan -> le composant ferme CH4 et se reconnecte.
    final retours = StreamController<void>.broadcast();
    final ecoute = _mobile ? AppLifecycleListener(onResume: () => retours.add(null)) : null;
    final q = QoviApp(
      api: cfg.api,
      sitePub: cfg.sitePub,
      keyU: kAloneUc,
      raison: kDpwRaison,
      ins: ins,
      ch4Port: kCh4Port,
      bascule: _mobile ? (u) => launchUrl(u, mode: LaunchMode.externalApplication).then((_) {}) : null,
      retours: _mobile ? retours.stream : null,
    );
    _q = q;
    if (_cancelled) q.annule();
    final QoviGo go;
    try {
      go = await q.connecte(email, act: preAct(preset), etat: (e) {
        switch (e) {
          case QoviEtat.ouverture:
            step(T.stepOpen);
          case QoviEtat.attenteVote:
            step(T.stepValidate);
          case QoviEtat.recu:
            step(T.stepReceived);
          case QoviEtat.basculeQovi:
            break;
        }
      });
    } on QoviRefus catch (r) {
      throw AloneError(texteRefus(r), tip: r.tip);
    } finally {
      ecoute?.dispose();
      await retours.close();
      _q = null;
    }
    if (_cancelled) throw AloneError(T.cancelled);
    return _ch5(go.act, go.ch5U, share);
  }

  /// Texte d'un refus du composant, dans la langue de DpW.
  static String texteRefus(QoviRefus r) {
    final m = {'Tip': r.tipMap};
    final ins = r.code == null ? null : T.insKo(r.code!);
    return switch (r.erreur) {
      QoviErreur.injoignable => T.qoviDown(r.hote ?? ''),
      QoviErreur.illisible => T.qoviBad,
      QoviErreur.refusOuverture => ins ?? tipText(m, T.qoviRefused),
      QoviErreur.ch4Injoignable => T.ch4Down(r.hote ?? ''),
      QoviErreur.delai => T.noApproval,
      QoviErreur.annule => T.cancelled,
      QoviErreur.refus => ins ?? tipText(m, T.reqRefused),
      QoviErreur.cle => T.insCle,
      QoviErreur.ch5 => T.insCh5,
    };
  }

  // ── 3. CH5 : remise de la cle du trousseau ──────────────────────────────
  Future<String> _ch5(String act, String ch5U, bool share) async {
    final Socket s;
    try {
      s = await SecureSocket.connect(cfg.dpwHost, kCh5Port, timeout: _delai);
    } catch (_) {
      throw AloneError(T.dpwDown(cfg.dpwHost));
    }
    try {
      final x = {
        'g': {'u': act},
        'c': {
          'Mob': {'U': mobU},
          'SoK': {'b': share},
        },
      };
      final act32 = act.replaceAll('-', '').toLowerCase();
      final k = g1Key(ch5U, kG1Ch5);
      s.add(ChFraming.frame(utf8.encode(act32 + g1Seal(k, 'ch5q|$act32', jsonEncode(x)))));
      final rep = await oneFrame(s, const Duration(seconds: 60));
      if (rep == null) throw AloneError(T.dpwNoReply);
      final clr = g1Open(k, 'ch5r|$act32', rep);
      if (clr == null) throw AloneError(_refus(rep));
      final m = jsonDecode(clr);
      final a = m is Map ? m['a'] : null;
      final sk = a is Map ? a['SoK'] : null;
      final sok = (sk is Map ? sk['U'] : null)?.toString().toLowerCase() ?? '';
      if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sok)) {
        throw AloneError(T.keyMissing);
      }
      return sok;
    } finally {
      s.destroy();
    }
  }

  /// Lit UNE trame (4 octets de longueur + charge) ; null si rien ou delai.
  static Future<String?> oneFrame(Socket s, Duration t) async {
    final c = Completer<String?>();
    var buf = Uint8List(0);
    final sub = s.listen((d) {
      buf = ChFraming.drain(Uint8List.fromList([...buf, ...d]), (p) {
        if (!c.isCompleted) c.complete(utf8.decode(p, allowMalformed: true));
      });
    }, onDone: () {
      if (!c.isCompleted) c.complete(null);
    }, onError: (_) {
      if (!c.isCompleted) c.complete(null);
    });
    try {
      return await c.future.timeout(t, onTimeout: () => null);
    } finally {
      await sub.cancel();
    }
  }

  /// Lot 30 : identifiant impose accepte seulement s'il a la forme d'un UUID
  /// (il part tel quel vers le serveur et dans le lien de Qovi).
  static String? preAct(String? a) =>
      a != null && RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$').hasMatch(a) ? a : null;

  /// Lot 28 : numero du refus (Tip.t[0]) ; null s'il n'y en a pas.
  static int? tipNo(Map m) {
    final tip = m['Tip'];
    final t = tip is Map ? tip['t'] : null;
    return t is List && t.isNotEmpty ? int.tryParse('${t.first}') : null;
  }

  /// Texte d'un refus (Tip) de Qovi, sur CH1 comme sur CH4. Un numero connu
  /// (Tip.t[0], ex. 441) donne son texte dans la langue de DpW, avec %Waits
  /// remplace par la valeur recue ; sinon le texte Tip.s, sinon le numero
  /// (un refus n'est jamais masque). Lot 18 (MoB.4).
  static String tipText(Map m, String fallback) {
    final tip = m['Tip'];
    if (tip is! Map) return '$fallback.';
    final t0 = tip['t'];
    if (t0 is List && t0.isNotEmpty) {
      final n = int.tryParse('${t0.first}');
      final known = n == null ? null : T.tip(n, _tipVar(t0, '%Waits'));
      if (known != null) return known;
    }
    final s = tip['s'];
    if (s is String && s.isNotEmpty && s.length < 200) return '$fallback : $s';
    final t = tip['t'];
    if (t is List && t.isNotEmpty) return '$fallback (${T.message(t.first)}).';
    return '$fallback.';
  }

  /// Valeur qui suit [name] dans Tip.t (paires '%Nom', valeur) ; vide si
  /// absente. Nettoyee : sans caracteres de controle, 16 caracteres au plus.
  static String _tipVar(List t, String name) {
    for (var i = 1; i + 1 < t.length; i++) {
      if (t[i] == name) {
        final v = '${t[i + 1] ?? ''}'.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '').trim();
        return v.length > 16 ? '' : v;
      }
    }
    return '';
  }

  static String _refus(String rep) {
    try {
      final m = jsonDecode(rep);
      final tip = m is Map ? m['Tip'] : null;
      final s = tip is Map ? tip['s'] : null;
      if (s is String && s.length < 40) return T.dpwRefusedWhy(s);
    } catch (_) {}
    return T.dpwRefused;
  }
}
