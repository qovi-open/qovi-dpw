// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Marc Gandar
// FILEVER ins_app.dart · 2026-11-30 · lot 34 (TLP.43, cle par installation)
// Branche le module commun shared/qovi_ins dans DpW (insClientAuto) :
//   - Android 12+ (API 31) : coffre materiel, canal 'qovi/ins'
//     (android/.../qovi_ins/QoviInsKeystore.kt, copie du module) ;
//   - Windows : cle chiffree par DPAPI (compte Windows) ;
//   - Linux : trousseau de session (secret-tool), sinon fichier 0600 ;
//   - Android plus ancien : fichier 0600 du dossier de l'app.
// Le niveau obtenu (materiel / systeme / logiciel) est affiche dans les
// reglages, honnetement. Libelle de l'appareil (« samsung SM-S928B ») :
// montre dans le vote et dans la page Admin du site, jamais un secret.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qovi_ins/qovi_ins.dart';

const MethodChannel _ins = MethodChannel('qovi/ins');
const MethodChannel _qovi = MethodChannel('dpw/qovi');

Future<InsClient>? _cache;

/// Client de la cle d'installation, cree une fois.
Future<InsClient> insClient() => _cache ??= _cree().catchError((Object e) {
      _cache = null; // nouvel essai a la prochaine connexion
      throw e;
    });

Future<InsClient> _cree() async {
  final dir = await getApplicationSupportDirectory();
  var lbl = Platform.localHostname;
  if (Platform.isAndroid) {
    try {
      lbl = await _qovi.invokeMethod<String>('model') ?? lbl;
    } catch (_) {}
  }
  return insClientAuto(
    dir: dir.path,
    app: 'DpW',
    label: lbl,
    canal: Platform.isAndroid ? (m, a) => _ins.invokeMethod<Object?>(m, a) : null,
  );
}

/// Niveau du coffre (« materiel », « systeme », « logiciel »), vide si
/// indisponible.
Future<String> insNiveau() async {
  try {
    return (await insClient()).vault.niveau;
  } catch (_) {
    return '';
  }
}
