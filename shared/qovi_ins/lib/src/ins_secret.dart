// SPDX-License-Identifier: MPL-2.0
// Copyright (C) 2026 Marc Gandar
// FILEVER ins_secret.dart · 2026-11-30 · qovi_ins 0.2.0 (DpW lot 34)
// Linux : trousseau de la session (libsecret : GNOME Keyring, KWallet...) par
// l'outil `secret-tool` (paquet libsecret-tools), sans paquet Dart tiers.
// Attributs : service=qovi_ins, app=<app>, key=<cle>. La valeur passe par
// l'entree standard, jamais dans la ligne de commande (invisible dans ps).
// SecretStore.essaie() verifie que le trousseau repond (ecriture + relecture
// d'une sonde) ; sinon l'app retombe sur le fichier 0600 (niveau logiciel).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ins_vault.dart';

class SecretStore implements InsStore {
  SecretStore._(this.app);

  final String app;
  static const Duration _delai = Duration(seconds: 20);

  List<String> _attr(String k) => ['service', 'qovi_ins', 'app', app, 'key', k];

  /// Un SecretStore qui marche, ou null (pas de secret-tool, pas de session
  /// D-Bus, trousseau refuse...).
  static Future<SecretStore?> essaie(String app) async {
    if (!Platform.isLinux) return null;
    final s = SecretStore._(app);
    try {
      const sonde = 'sonde';
      await s.set('sonde', sonde);
      return await s.get('sonde') == sonde ? s : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String?> get(String k) async {
    final r = await Process.run('secret-tool', ['lookup', ..._attr(k)], stdoutEncoding: utf8).timeout(_delai);
    if (r.exitCode != 0) return null; // absent
    final v = (r.stdout as String).replaceAll(RegExp(r'[\r\n]+$'), '');
    return v.isEmpty ? null : v;
  }

  @override
  Future<void> set(String k, String? v) async {
    if (v == null) {
      final r = await Process.run('secret-tool', ['clear', ..._attr(k)]).timeout(_delai);
      if (r.exitCode != 0 && r.exitCode != 1) throw StateError('secret-tool clear');
      return;
    }
    final p = await Process.start('secret-tool', ['store', '--label=Qovi $app ($k)', ..._attr(k)]);
    p.stdin.add(utf8.encode(v));
    await p.stdin.close();
    unawaited(p.stdout.drain<void>());
    unawaited(p.stderr.drain<void>());
    final code = await p.exitCode.timeout(_delai, onTimeout: () {
      p.kill();
      return -1;
    });
    if (code != 0) throw StateError('secret-tool store');
  }
}
