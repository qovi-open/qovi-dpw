// SPDX-License-Identifier: MPL-2.0
// Copyright (C) 2026 Marc Gandar
// FILEVER ins_vault.dart · 2026-11-30 · qovi_ins 0.2.0 (DpW lot 34 : niveau « systeme » ; 0.1.0 : TLP.43)
// Coffres de cle et stockage de l'app.
//   InsVault    : interface d'un coffre (une paire P-256 par alias).
//   ChannelVault: coffre materiel d'Android (Keystore) par un canal fourni par
//                 l'app (MethodChannel 'qovi/ins' + android/QoviInsKeystore.kt).
//   SoftVault   : cle logicielle gardee dans un InsStore ; son niveau depend
//                 du stockage : « systeme » s'il est protege par le systeme
//                 (DPAPI sous Windows, libsecret sous Linux), sinon « logiciel ».
//   InsStore    : petit stockage cle -> texte fourni par l'app ;
//                 FileInsStore = un fichier JSON en 0600.
// SECURITE : une cle privee ne sort jamais du coffre materiel ; en SoftVault
// elle n'est ni journalisee ni affichee.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'ins_crypto.dart';

abstract class InsVault {
  /// « materiel » (coffre du telephone, non exportable), « systeme » (protege
  /// par le compte de l'utilisateur : DPAPI, libsecret) ou « logiciel »
  /// (fichier 0600). Affichage honnete, page publique.
  String get niveau;

  /// Cle publique (65 octets, base64url) de l'alias, ou null s'il n'existe pas.
  Future<String?> pub(String alias);

  /// Cree la paire de l'alias (remplace l'ancienne) ; rend la cle publique.
  Future<String> create(String alias);

  /// Signe le texte UTF-8 [msg] ; rend r||s 64 octets en base64url.
  Future<String> sign(String alias, String msg);

  /// ECDH avec le point [ePub] (65 octets, base64url) : x brut, 32 octets.
  Future<Uint8List> ecdh(String alias, String ePub);

  /// Efface la paire de l'alias (revocation, reenregistrement).
  Future<void> erase(String alias);
}

abstract class InsStore {
  Future<String?> get(String k);
  Future<void> set(String k, String? v);
}

/// Stockage dans un fichier JSON lisible par le seul utilisateur (0600).
class FileInsStore implements InsStore {
  FileInsStore(String dir) : _f = File('$dir${Platform.pathSeparator}qovi_ins.json');
  final File _f;

  Future<Map<String, dynamic>> _lire() async {
    try {
      if (!await _f.exists()) return {};
      final m = jsonDecode(await _f.readAsString());
      return m is Map<String, dynamic> ? m : {};
    } catch (_) {
      return {};
    }
  }

  @override
  Future<String?> get(String k) async {
    final v = (await _lire())[k];
    return v is String ? v : null;
  }

  @override
  Future<void> set(String k, String? v) async {
    final m = await _lire();
    if (v == null) {
      m.remove(k);
    } else {
      m[k] = v;
    }
    await _f.parent.create(recursive: true);
    final tmp = File('${_f.path}.tmp');
    await tmp.writeAsString(jsonEncode(m), flush: true);
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['600', tmp.path]);
      } catch (_) {}
    }
    await tmp.rename(_f.path);
  }
}

/// Cle logicielle : le prive (32 octets) est garde dans [store] sous « k.<alias> ».
class SoftVault implements InsVault {
  SoftVault(this.store, {this.niveau = 'logiciel'});
  final InsStore store;

  @override
  final String niveau;

  Future<Uint8List?> _d(String alias) async {
    final s = await store.get('k.$alias');
    if (s == null) return null;
    try {
      final d = InsCrypto.unb64u(s);
      return d.length == 32 ? d : null;
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List> _need(String alias) async {
    final d = await _d(alias);
    if (d == null) throw StateError('cle absente');
    return d;
  }

  @override
  Future<String?> pub(String alias) async {
    final d = await _d(alias);
    return d == null ? null : InsCrypto.b64u(InsCrypto.pubOf(d));
  }

  @override
  Future<String> create(String alias) async {
    final (d, p) = InsCrypto.genKey();
    await store.set('k.$alias', InsCrypto.b64u(d));
    return InsCrypto.b64u(p);
  }

  @override
  Future<String> sign(String alias, String msg) async =>
      InsCrypto.b64u(InsCrypto.sign(await _need(alias), Uint8List.fromList(utf8.encode(msg))));

  @override
  Future<Uint8List> ecdh(String alias, String ePub) async =>
      InsCrypto.ecdh(await _need(alias), InsCrypto.unb64u(ePub));

  @override
  Future<void> erase(String alias) => store.set('k.$alias', null);
}

/// Coffre materiel par un canal de l'app. [invoke] = (methode, arguments) ->
/// resultat, typiquement `(m, a) => MethodChannel('qovi/ins').invokeMethod(m, a)`.
/// Methodes : pub, create, sign (msg base64url -> DER base64url), ecdh, erase.
class ChannelVault implements InsVault {
  ChannelVault(this.invoke, {this.niveau = 'materiel'});
  final Future<Object?> Function(String method, Map<String, Object?> args) invoke;

  @override
  final String niveau;

  @override
  Future<String?> pub(String alias) async {
    final r = await invoke('pub', {'alias': alias});
    return r is String && r.isNotEmpty ? r : null;
  }

  @override
  Future<String> create(String alias) async {
    final r = await invoke('create', {'alias': alias});
    if (r is! String || r.isEmpty) throw StateError('creation de cle impossible');
    InsCrypto.pubKey(InsCrypto.unb64u(r)); // controle : point valide
    return r;
  }

  @override
  Future<String> sign(String alias, String msg) async {
    final r = await invoke('sign', {'alias': alias, 'msg': InsCrypto.b64u(utf8.encode(msg))});
    if (r is! String || r.isEmpty) throw StateError('signature impossible');
    return InsCrypto.b64u(InsCrypto.derToRaw(InsCrypto.unb64u(r)));
  }

  @override
  Future<Uint8List> ecdh(String alias, String ePub) async {
    InsCrypto.pubKey(InsCrypto.unb64u(ePub)); // point SUR la courbe, avant le coffre
    final r = await invoke('ecdh', {'alias': alias, 'e': ePub});
    if (r is! String) throw StateError('ECDH impossible');
    final z = InsCrypto.unb64u(r);
    if (z.length != 32) throw StateError('ECDH invalide');
    return z;
  }

  @override
  Future<void> erase(String alias) async {
    await invoke('erase', {'alias': alias});
  }
}
