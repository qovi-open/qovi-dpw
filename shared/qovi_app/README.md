<!-- SPDX-License-Identifier: MPL-2.0 -->
# qovi_app — connexion d'une app à Qovi (sans widget)

Licence : MPL-2.0. Chaque fichier porte son en-tête SPDX.

Un seul code de connexion pour toutes les apps (DpWc, GtWc, puis les apps
des clients) : l'app garde ses écrans et ses textes, `qovi_app` fait le reste.

```dart
final q = QoviApp(
  api: 'https://tst.qovi.ch', sitePub: '<clé publique du site>',
  keyU: '<clé générique publique de l’app>', raison: 'Ouverture de …',
  ins: await insClientAuto(dir: …, app: 'MonApp', label: …),
  bascule: mobile ? (uri) => launchUrl(uri, …) : null, // ouvre l’app Qovi
  retours: mobile ? fluxRetourPremierPlan : null,     // ferme CH4 au retour
);
try {
  final go = await q.connecte(email, etat: (e) => afficher(e));
  // go.act (g.u de la trame Go), go.ch5U (64 hexa) -> CH5 de l’app
} on QoviRefus catch (r) {
  // r.erreur, r.code (Tip.c), r.suite (InsSuite), r.tip (Tip.t[0]), r.tipMap
}
```

Étapes : CH1 `POST <api>/RST/SiT_1_Edr` corps `{"v":1,"m":"app","p":…}`
(jamais `?P=`), champ `c.InsNew` ou `c.Ins` signé (module `qovi_ins`) ;
CH4 TLS `<hôte api>:6404` en G1, `i:1` puis `i:2` (le vote) une seule fois,
reconnexion par `i:1` seul ; Go chiffré (`Ch5.E`/`Ch5.X`) déchiffré pour
l'installation ; refus §6 du contrat TLP.43 (effacer et réenregistrer,
attendre l'administrateur, erreur), jamais en boucle automatique.

Dépendances : `qovi_ins` (MPL-2.0), `fid_cmp` (trames et enveloppe G1).
