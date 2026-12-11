<!-- SPDX-License-Identifier: MPL-2.0 -->
# qovi_ins — une clé par installation d'app Qovi

Licence : MPL-2.0 (décision du 30.11.2026). Chaque fichier porte son en-tête SPDX.

Contrat : TLP.43 v1 (`claude/2026-11-30_contrat_TLP43_cle_par_installation.md`).

- Une paire **P-256** par installation ET par couple *site × adresse* (alias
  `qins-` + 16 hexa de SHA-256(`<identifiant public du site>|<adresse>`)).
- Signature ECDSA-SHA256, **r‖s brut 64 octets**, base64url sans « = ».
- Clé publique : point non compressé de 65 octets, base64url sans « = ».
- Chaînes signées : `QINS1-ADD|g.u|Key.U|SaM.U|adresse|App|Lbl|Pub|t|n`
  (enregistrement + 1re connexion) et `QINS1|g.u|Key.U|SaM.U|adresse|t|n`.
- Clé de session : `Ch5.E` + `Ch5.X` → ECDH (x brut 32 o) → HKDF-SHA256
  (salt `QINS1-CH5|g.u`, info `QINS1-CH5-K`) → AES-256-GCM
  (aad `QINS1-CH5|g.u|inss.uk`, X = nonce 12 ‖ chiffré ‖ tag 16).

Coffres :
- Android API 31 et plus : Keystore (non exportable, StrongBox si dispo) par
  `android/QoviInsKeystore.kt`, que l'app copie dans ses sources et branche
  sur le canal `qovi/ins` ; côté Dart : `ChannelVault`.
- Windows : `SoftVault` sur `dpapiStore(dir)` (clé chiffrée par DPAPI,
  lisible par le seul compte Windows de ce poste) — niveau **systeme**.
- Linux : `SoftVault` sur `SecretStore` (trousseau de session via
  `secret-tool`, paquet libsecret-tools) — niveau **systeme** ; sinon fichier
  0600 — niveau **logiciel**.
- Android < 31 : `SoftVault` sur fichier 0600 — niveau **logiciel**.
- `insClientAuto(dir:, app:, label:, canal:)` choisit tout seul (0.2.0).
- Niveaux affichés honnêtement : `materiel`, `systeme`, `logiciel`. TPM :
  pas implémenté en raison du coût additionnel que nos clients ne sont pas
  prêts à engager maintenant.
