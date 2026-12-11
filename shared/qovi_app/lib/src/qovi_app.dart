// SPDX-License-Identifier: MPL-2.0
// Copyright (C) 2026 Marc Gandar
// FILEVER qovi_app.dart · 2026-12-07 · qovi_app 0.1.1 (DpW lot 35 : R1 vote toujours demande, R3 Go chiffre exige ; 0.1.0 : lot 34, coeur du GtWc lot 24)
// Connexion d'une app a Qovi JUSQU'AU GO, sans widget ni Flutter :
//   1. CH1  POST <api>/RST/SiT_1_Edr, corps {"v":1,"m":"app","p":<b64u x>}
//      (regle de Marc du 06.10 : plus jamais ?P=). Cle generique de l'app
//      (keyU) + cle PUBLIQUE du site ; champ c.InsNew (1re connexion =
//      enregistrement, UN seul vote) ou c.Ins, signe par la cle de
//      l'installation (qovi_ins). g.u = identifiant de la demande, tire ici
//      (ou impose par l'app quand elle a deja ouvert Qovi avec lui).
//   2. CH4  TLS <hote api>:6404, en G1 : seule l'empreinte (kid) de Prv_NaP
//      part en tete. i:1 puis, 500 ms apres, i:2 (le vote), UNE seule fois ;
//      la bascule vers Qovi part apres i:2. Si le canal tombe, reconnexion et
//      i:1 SEUL : le serveur renvoie le GO deja donne. Au retour de l'app au
//      premier plan (flux [retours]), CH4 est ferme volontairement pour forcer
//      cette reconnexion (le GO a pu partir sur une connexion morte).
//   3. GO   Ch5.U en clair (demande non signee) ou Ch5.E/Ch5.X (signee) :
//      dechiffre pour l'installation avec le g.u de la TRAME Go ; echec = on
//      n'ouvre pas CH5. 0.1.1 (R3, relecture GtWc) : une demande partie SIGNEE
//      n'accepte qu'un Go chiffre ; un Go en clair = refus ch5 (lien cle <->
//      session garanti).
//   0.1.1 (R1) : le vote (i:2) n'est considere comme demande qu'une fois
//      reellement envoye ; si CH4 tombe avant (retour au premier plan dans les
//      500 ms), la connexion suivante le redemande.
//   Refus : code lisible dans Tip.c (TLP.43 v1.2) ; conduite §6 appliquee ici
//   (effacer la cle / retenir a.Ins.u), jamais de boucle automatique.
// SECURITE : Ch5.U et Prv_NaP ne sont jamais journalises ni rendus dans un
// refus ; le lien vers Qovi ne porte que g.u (pas un secret).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:fid_cmp/fid_cmp.dart' show ChFraming, G1;
import 'package:qovi_ins/qovi_ins.dart';

const int _resKo = 1; // Res_Ko_ic
const int _resEx = 5; // Res_Ex_ic

/// Etape en cours, pour l'affichage de l'app.
enum QoviEtat { ouverture, attenteVote, basculeQovi, recu }

/// Nature d'un echec.
enum QoviErreur {
  /// CH1 injoignable ([QoviRefus.hote]).
  injoignable,

  /// Reponse de Qovi illisible.
  illisible,

  /// Demande refusee a l'ouverture (CH1) : voir code / tip.
  refusOuverture,

  /// CH4 injoignable au premier essai ([QoviRefus.hote] = hote:port).
  ch4Injoignable,

  /// Pas de GO dans le delai.
  delai,

  /// Annule par l'app.
  annule,

  /// Demande refusee pendant l'attente (CH4) : voir code / tip.
  refus,

  /// Cle de l'installation indisponible : demande non signee, non envoyee.
  cle,

  /// GO chiffre illisible pour cette installation : CH5 n'est pas ouvert.
  ch5,
}

class QoviRefus implements Exception {
  QoviRefus(this.erreur, {this.code, this.tipMap, this.hote});

  final QoviErreur erreur;

  /// Code lisible (Tip.c), ex. « ins-attente » ; null s'il n'y en a pas.
  final String? code;

  /// Objet Tip recu tel quel (r, s, t, c) pour les textes de l'app.
  final Map? tipMap;

  final String? hote;

  /// Conduite §6 pour un code d'installation (deja appliquee a la cle).
  InsSuite? get suite => code == null ? null : insSuite(code!);

  /// Numero du refus (Tip.t[0], ex. 575), null sinon.
  int? get tip {
    final t = tipMap?['t'];
    return t is List && t.isNotEmpty ? int.tryParse('${t.first}') : null;
  }

  @override
  String toString() => 'QoviRefus(${erreur.name}${code == null ? '' : ' $code'}${tip == null ? '' : ' $tip'})';
}

/// GO recu : g.u de la trame Go et cle CH5 (64 hexa, secret : ne pas journaliser).
class QoviGo {
  const QoviGo(this.act, this.ch5U);
  final String act;
  final String ch5U;
}

/// Lien qui ouvre l'app Qovi sur la demande [act].
Uri qoviAuthUri(String api, String act) => Uri.parse(api).replace(path: '/app/auth', queryParameters: {'act': act});

/// Identifiant de demande (UUID v4, minuscules).
String qoviUuid() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// Code de refus lisible (Tip.c) d'un message, ou null.
String? qoviCode(Map m) {
  final tip = m['Tip'];
  final c = tip is Map ? tip['c'] : null;
  return c is String && RegExp(r'^[a-z0-9-]{2,24}$').hasMatch(c) ? c : null;
}

enum _Fin { go, refus, coupe }

/// Une connexion a la fois par objet ; [annule] l'interrompt.
class QoviApp {
  QoviApp({
    required this.api,
    required this.sitePub,
    required this.keyU,
    required this.raison,
    this.ins,
    this.bascule,
    this.retours,
    this.ch4Port = 6404,
    this.attente = const Duration(seconds: 130),
  });

  /// https://<qovi> (CH1 ; CH4 sur le meme hote).
  final String api;

  /// Cle PUBLIQUE du site (64 hexa).
  final String sitePub;

  /// Cle generique publique de l'app (k_Alone, k_GtW...).
  final String keyU;

  /// Raison affichee sur le mobile pendant le vote.
  final String raison;

  /// Cle de l'installation ; null = demande non signee (ancien mode, refusee
  /// quand le site exige la signature).
  final InsClient? ins;

  /// Ouvre l'app Qovi sur la demande (mobile) ; null = rien (poste de bureau :
  /// la notification reveille Qovi). Tout echec doit rester silencieux.
  final Future<void> Function(Uri lien)? bascule;

  /// Un evenement a chaque retour de l'app au premier plan (mobile).
  final Stream<void>? retours;

  final int ch4Port;
  final Duration attente;

  static const Duration _delai = Duration(seconds: 10);
  Socket? _ch4;
  bool _annule = false;
  String _email = '';
  Map? _goA; // a du Go chiffre (Ch5.E/X) en attente de dechiffrement
  bool _signe = false; // la demande est partie signee (InsNew / Ins)
  bool _voteParti = false; // i:2 reellement envoye sur CH4
  (String?, Map?, Map)? _ko; // code, Tip et a d'un Ko de CH4

  void annule() {
    _annule = true;
    _ch4?.destroy();
  }

  /// Rend le GO ; leve [QoviRefus] sinon. [act] : identifiant impose (UUID).
  Future<QoviGo> connecte(String email, {String? act, void Function(QoviEtat e)? etat}) async {
    _email = email;
    _goA = null;
    _ko = null;
    _signe = false;
    _voteParti = false;
    etat?.call(QoviEtat.ouverture);
    final (nap, gu) = await _ouvre(email, act ?? qoviUuid());
    if (_annule) throw QoviRefus(QoviErreur.annule);
    etat?.call(QoviEtat.attenteVote);
    StreamSubscription<void>? sub;
    sub = retours?.listen((_) => _ch4?.destroy());
    try {
      final go = await _attends(nap, gu, etat);
      etat?.call(QoviEtat.recu);
      return go;
    } finally {
      await sub?.cancel();
    }
  }

  // ── 1. CH1 : POST app ───────────────────────────────────────────────────
  Future<(String, String)> _ouvre(String email, String act) async {
    final c = <String, Object>{
      'Key': {'U': keyU},
      'SaM': {'U': sitePub},
    };
    final i = ins;
    if (i != null) {
      try {
        c.addAll(await i.champ(gu: act, keyU: keyU, sitePub: sitePub, email: email));
        _signe = true;
      } catch (_) {
        throw QoviRefus(QoviErreur.cle);
      }
    }
    final x = {
      'g': {
        'u': act,
        'p': {'e': email, 'r': raison},
      },
      'c': c,
    };
    final p = base64Url.encode(utf8.encode(jsonEncode(x)));
    final base = Uri.parse(api);
    final http = HttpClient()..connectionTimeout = _delai;
    String body;
    try {
      final req = await http.postUrl(base.replace(path: '/RST/SiT_1_Edr')).timeout(_delai);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'v': 1, 'm': 'app', 'p': p}));
      final res = await req.close().timeout(_delai);
      body = await res.transform(utf8.decoder).join().timeout(_delai);
    } catch (_) {
      throw QoviRefus(QoviErreur.injoignable, hote: base.host);
    } finally {
      http.close(force: true);
    }
    Map d;
    try {
      final o = jsonDecode(utf8.decode(base64.decode(base64.normalize(body.trim()))));
      if (o is! Map) throw const FormatException();
      d = o;
    } catch (_) {
      throw QoviRefus(QoviErreur.illisible);
    }
    final a = d['a'];
    final chx = a is Map ? a['ChX'] : null;
    final prv = chx is Map ? chx['Prv'] : null;
    final nap = prv is Map ? prv['u'] : null;
    if (nap is! String || nap.isEmpty) {
      final code = qoviCode(d);
      if (code != null) await _insKo(code, a is Map ? a : const {});
      final tip = d['Tip'];
      throw QoviRefus(QoviErreur.refusOuverture, code: code, tipMap: tip is Map ? tip : null);
    }
    return (nap, act);
  }

  // ── 2. CH4 : attente du GO ─────────────────────────────────────────────
  Future<QoviGo> _attends(String nap, String act, void Function(QoviEtat e)? etat) async {
    final host = Uri.parse(api).host;
    final kid = G1.ch4Kid(nap);
    final k = G1.key(nap, G1.lblCh4);
    final fin = DateTime.now().add(attente);
    var vote = true; // seule la 1re connexion demande le vote (i:2)
    var essai = 0;
    while (true) {
      if (_annule) throw QoviRefus(QoviErreur.annule);
      final reste = fin.difference(DateTime.now());
      if (reste <= Duration.zero) throw QoviRefus(QoviErreur.delai);
      final b = bascule;
      final r = await _ch4Une(host, kid, k, vote, reste, essai == 0,
          apresVote: vote && b != null
              ? () async {
                  etat?.call(QoviEtat.basculeQovi);
                  try {
                    await b(qoviAuthUri(api, act));
                  } catch (_) {}
                }
              : null);
      switch (r.$1) {
        case _Fin.go:
          final go = r.$2!;
          final goA = _goA;
          if (goA == null) {
            if (_signe) throw QoviRefus(QoviErreur.ch5); // R3 : Go en clair refuse
            return go;
          }
          // Go signe : Ch5 chiffre pour l'installation (§5), g.u de la trame Go.
          final i = ins;
          if (i == null) throw QoviRefus(QoviErreur.ch5);
          await i.retiens(sitePub, _email, goA);
          final ch5 = await i.ouvreCh5(sitePub, _email, go.act, goA);
          if (ch5 == null) throw QoviRefus(QoviErreur.ch5);
          return QoviGo(go.act, ch5);
        case _Fin.refus:
          final ko = _ko!;
          if (ko.$1 != null) await _insKo(ko.$1!, ko.$3);
          throw QoviRefus(QoviErreur.refus, code: ko.$1, tipMap: ko.$2);
        case _Fin.coupe:
          if (_annule) throw QoviRefus(QoviErreur.annule);
          if (_voteParti) vote = false; // R1 : sinon i:2 redemande au prochain essai
          essai++;
          // 1, 2, 3 s au plus : le temps que le reseau revienne au premier plan
          await Future<void>.delayed(Duration(seconds: essai < 3 ? essai : 3));
      }
    }
  }

  Future<(_Fin, QoviGo?)> _ch4Une(String host, String kid, Uint8List k, bool vote, Duration reste, bool premier,
      {Future<void> Function()? apresVote}) async {
    final Socket s;
    try {
      s = await SecureSocket.connect(host, ch4Port, timeout: _delai);
    } catch (_) {
      if (premier) throw QoviRefus(QoviErreur.ch4Injoignable, hote: '$host:$ch4Port');
      return (_Fin.coupe, null);
    }
    _ch4 = s;
    final done = Completer<(_Fin, QoviGo?)>();
    void fin((_Fin, QoviGo?) v) {
      if (!done.isCompleted) done.complete(v);
    }

    var buf = Uint8List(0);
    s.listen((data) {
      buf = ChFraming.drain(Uint8List.fromList([...buf, ...data]), (payload) {
        final clr = G1.open(k, 'ch4r|$kid', utf8.decode(payload, allowMalformed: true));
        if (clr == null) return; // non G1 ou altere : ignore
        final Object? m;
        try {
          m = jsonDecode(clr);
        } catch (_) {
          return;
        }
        if (m is! Map) return;
        final a = m['a'];
        final c5 = a is Map ? a['Ch5'] : null;
        final ch5 = (c5 is Map ? c5['U'] : null)?.toString().toLowerCase() ?? '';
        final g = m['g'];
        final act = (g is Map ? g['u'] : null)?.toString() ?? '';
        if (RegExp(r'^[0-9a-f]{64}$').hasMatch(ch5) && act.isNotEmpty) {
          _goA = null;
          fin((_Fin.go, QoviGo(act, ch5)));
        } else if (c5 is Map && c5['X'] is String && c5['E'] is String && act.isNotEmpty && a is Map) {
          _goA = a; // Go signe, dechiffre par _attends
          fin((_Fin.go, QoviGo(act, '')));
        } else {
          final tip = m['Tip'];
          final r = tip is Map ? tip['r'] : null;
          if (r == _resKo || r == _resEx) {
            _ko = (qoviCode(m), tip is Map ? tip : null, a is Map ? a : const {});
            fin((_Fin.refus, null));
          }
        }
      });
    }, onError: (_) => fin((_Fin.coupe, null)), onDone: () => fin((_Fin.coupe, null)));

    try {
      final i1 = jsonEncode({'g': {}, 'c': {'i': 1}});
      s.add(ChFraming.frame(utf8.encode(kid + G1.seal(k, 'ch4q|$kid', i1))));
      if (vote) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (!done.isCompleted) {
          final i2 = jsonEncode({'g': {}, 'c': {'i': 2}});
          s.add(ChFraming.frame(utf8.encode(G1.seal(k, 'ch4q|$kid', i2))));
          await s.flush(); // la demande de vote est partie avant toute bascule
          _voteParti = true;
          if (apresVote != null) await apresVote();
        }
      }
      return await done.future.timeout(reste, onTimeout: () => (_Fin.coupe, null));
    } catch (_) {
      return (_Fin.coupe, null);
    } finally {
      s.destroy();
      _ch4 = null;
    }
  }

  /// Conduite apres un refus lie a l'installation (§6) : c'est l'utilisateur
  /// qui relance la connexion, jamais une boucle automatique.
  Future<void> _insKo(String code, Map a) async {
    final i = ins;
    if (i == null) return;
    try {
      switch (insSuite(code)) {
        case InsSuite.reenregistrer:
          await i.oublie(sitePub, _email); // la prochaine connexion part en InsNew
        case InsSuite.attente:
          await i.retiens(sitePub, _email, a); // « Réessayer » partira en Ins
        case InsSuite.erreur:
        case InsSuite.autre:
          break;
      }
    } catch (_) {
      // coffre indisponible : le refus reste affiche tel quel
    }
  }
}
