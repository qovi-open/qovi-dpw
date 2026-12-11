// SPDX-License-Identifier: MPL-2.0
// Copyright (C) 2026 Marc Gandar
// FILEVER ins_auto.dart · 2026-11-30 · qovi_ins 0.2.0 (DpW lot 34)
// Fabrique : le meilleur coffre disponible sur la plateforme, sans Flutter.
//   Android API 31+ : coffre materiel (ChannelVault, canal fourni par l'app) -> « materiel »
//   Windows         : cle logicielle chiffree par DPAPI                        -> « systeme »
//   Linux           : cle logicielle dans le trousseau de session (libsecret)  -> « systeme »
//                     sinon fichier 0600                                       -> « logiciel »
//   Android < 31, autres : fichier 0600                                        -> « logiciel »
// L'identifiant d'installation (insU, pas un secret) suit le meme stockage
// que la cle, sauf sur Android materiel (fichier 0600 de l'app).
import 'dart:io';

import 'ins_proto.dart';
import 'ins_protege.dart';
import 'ins_secret.dart';
import 'ins_vault.dart';

/// [dir] : dossier prive de l'app (getApplicationSupportDirectory).
/// [canal] : Android seulement, `(m, a) => MethodChannel('qovi/ins').invokeMethod(m, a)`
/// (android/QoviInsKeystore.kt copie dans l'app). [app], [label] : libelles
/// montres dans le vote et dans la page Admin du site (jamais un secret).
Future<InsClient> insClientAuto({
  required String dir,
  required String app,
  required String label,
  Future<Object?> Function(String method, Map<String, Object?> args)? canal,
}) async {
  final file = FileInsStore(dir);
  InsVault vault = SoftVault(file);
  InsStore store = file;
  if (Platform.isAndroid && canal != null) {
    try {
      final sdk = await canal('sdk', const {});
      if (sdk is int && sdk >= 31) vault = ChannelVault(canal);
    } catch (_) {}
  } else if (Platform.isWindows) {
    store = dpapiStore(dir);
    vault = SoftVault(store, niveau: 'systeme');
  } else if (Platform.isLinux) {
    final s = await SecretStore.essaie(app);
    if (s != null) {
      store = s;
      vault = SoftVault(s, niveau: 'systeme');
    }
  }
  return InsClient(vault: vault, store: store, app: app, label: label);
}
