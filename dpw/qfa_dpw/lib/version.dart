// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Marc Gandar
// FILEVER version.dart · 2026-11-26 · lot 33 (W19 : toucher dans le cadre = photo)
// Version de l'app, affichee en bas des reglages. DOIT etre identique a la
// ligne `version:` de pubspec.yaml : test/version_test.dart le verifie.
const String kDpwVer = '3.7.8+347';

/// « 3.4.5 (333) » pour l'affichage.
String get dpwVerLabel {
  final p = kDpwVer.split('+');
  return p.length == 2 ? '${p[0]} (${p[1]})' : kDpwVer;
}
