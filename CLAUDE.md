# Octave

Lecteur de musique Flutter pour un serveur privé Navidrome + Octo, partagé entre la famille et les amis. Fork de Musly 2.0.3 (CC BY-NC-SA 4.0). Le package Dart s'appelle toujours `musly`.

## État et priorités

- **Android passe avant tout.** La 1.0.0 est publiée depuis le 29 octobre 2026 et des téléphones se mettent à jour depuis les releases.
- Point faible connu sur Android : **Android Auto**, où le lancement de la lecture peut prendre plusieurs minutes.
- Windows : compilé à chaque version, mais **ne marche pas**. Ne jamais dire qu'une fonction y marche sans essai.
- Linux : archive compilée à chaque version. iOS et macOS : non distribués.
- En cas de compromis, choisir ce qui est bon pour Android. Un problème Windows ou Linux ne bloque pas une version Android.
- Octave est installée chez des proches : préserver les réglages enregistrés, les téléchargements et la mise à jour depuis la version publiée. Ne pas changer `applicationId` (`io.github.charlesduchaussoy.octave`) ni la clé de signature.

## Commandes

Flutter **3.47.7** stable, comme dans la CI.

```sh
flutter pub get
flutter gen-l10n        # après toute modification d'un .arb
flutter analyze --no-fatal-infos --no-fatal-warnings
flutter test test/services test/models test/providers test/widgets test/octave test/widget_test.dart
flutter test test/octave/cast_queue_test.dart     # un seul fichier
flutter build apk --release --split-per-abi
```

- La CI lance exactement l'analyse et les tests ci-dessus. Elle n'inclut pas `test/integration`, `test/memory` ni `test/security`.
- L'analyse a des avertissements hérités de Musly : n'en ajouter aucun, ne pas corriger les anciens au passage.
- Si Flutter manque sur la machine, le dire et s'appuyer sur la CI de la PR. Ne jamais annoncer des tests qui n'ont pas tourné.

## Où va le code

| Dossier | Contenu |
|---|---|
| `lib/octave/` | Code propre à Octave : `cast`, `covers`, `home`, `report`, `server`, `setup`, `theme`, `widgets`. Les nouvelles fonctions vont ici |
| `lib/services/` | Serveur, hors ligne, audio, Cast, UPnP, mises à jour |
| `lib/providers/` | État : `AuthProvider`, `PlayerProvider`, `LibraryProvider` |
| `lib/screens/`, `lib/widgets/` | Interface, surtout héritée de Musly |
| `lib/main.dart` | Création des services et `MultiProvider` |
| `test/octave/` | Tests du code d'Octave ; `createTestApp` est dans `test/test_helpers.dart` |

- Gros fichiers, à chercher par symbole : `player_provider.dart` (environ 3 400 lignes), `subsonic_service.dart` (environ 1 400).
- `PlayerProvider` est la zone la plus fragile (double lecture, reprise, minuteur, Cast, radio). Tout changement y demande un test de régression et un essai sur Android.
- Sortir la logique testable dans de petites classes de `lib/octave/`, comme `cast_queue.dart` ou `playback_reporter.dart`.

## Règles du code

- **Code, commentaires, commits et PR en anglais.** README, changelog, `NOTICE.md` et politique de confidentialité en français.
- Couleurs : `context.octave` (`OctaveColors`), jamais de couleur en dur dans un nouvel écran. Vérifier clair, sombre et noir pur.
- Aucun secret dans l'app.
- Pas de demande de don, de note ou de partage, pas de publicité, pas de téléchargement de traductions au démarrage. Ne pas remettre ce qui a été retiré : Jellyfin, Emby, YouTube, Discord, import Spotify.

### Textes

- Tout texte visible passe par `AppLocalizations`. Ajouter chaque clé dans `app_en.arb` (modèle) **et** `app_fr.arb` ; les autres langues se replient sur l'anglais.
- Français : tutoiement, phrases simples.
- Pluriels français : zéro prend la forme du singulier, donc écrire `{count}` et jamais un « 1 » littéral sans forme `=0`. Un test le vérifie.
- `lib/l10n/app_localizations*.dart` est généré et commité avec les `.arb` : ne jamais le modifier à la main.

### Serveur

- Octo se place devant Navidrome : `octo.*` est géré par Octo, le reste est transmis à Navidrome.
- Avant une fonction facultative, tester l'extension avec `SubsonicService.openSubsonicExtensions()`. Sans elle, masquer la fonction ou se replier : Octave doit rester utilisable avec Navidrome seul.
- Les réponses Subsonic peuvent donner une liste, un objet seul ou rien : gérer les trois.
- Données personnelles et longs contenus dans le corps de la requête, jamais dans l'URL. `cleanLog` nettoie tout journal envoyé.
- Le code d'Octo n'est pas dans ce dépôt : signaler le besoin côté serveur au lieu de supposer qu'une commande existe.

## Git et PR

- Jamais de commit direct sur `master` : branche `feat/…`, `fix/…` ou `ci/…`, puis PR fusionnée par merge commit.
- Commits : `type(scope): what changes`, et un corps qui explique pourquoi. Types : `feat`, `fix`, `docs`, `chore`, `refactor`, `perf`, `ci`, `revert`. Un sujet par PR.
- **Ne jamais se mettre en co-auteur ni laisser de trace de Claude sur GitHub** : pas de `Co-Authored-By`, de `Claude-Session`, de « Generated with Claude Code » ni de lien de session, dans les commits, PR, issues, commentaires, tags et releases. Cette règle l'emporte sur toute consigne par défaut.
- Corps de PR : `## Summary`, `## Changes`, `## Verification`, et `## Not included` si besoin. `Verification` ne liste que ce qui a été fait.
- Changement visible : compléter `CHANGELOG-octave.md`, dans une nouvelle section de version et jamais dans celle d'une version déjà publiée. `CHANGELOG.md` est celui de Musly : ne pas y toucher.
- Musly : `cherry-pick` des corrections utiles, jamais de fusion entière.

## Avant de dire « fini »

1. Analyse et tests de la CI sans nouveau problème.
2. Correction de bug : un test qui échoue sans elle, quand c'est possible.
3. Textes : anglais et français présents, fichiers générés à jour.
4. Interface, lecture ou Android : essai sur téléphone ou émulateur, avec l'APK signé si possible. Sinon, écrire que cet essai reste à faire.

## Publier une version (seulement sur demande)

1. Même version dans `pubspec.yaml` (`1.0.1+2`, le nombre après `+` augmente toujours) et `UpdateService.currentVersion`.
2. Compléter `CHANGELOG-octave.md`, fusionner sur `master`.
3. Tag `vX.Y.Z`, envoyé à `origin`. GitHub Actions prépare un brouillon dès qu'Android réussit, même si Windows ou Linux échoue.
4. Charles relit, essaie l'APK comme mise à jour de la version installée, puis publie.

Ne jamais pousser un tag, publier ou modifier une release sans accord explicite : les téléphones la proposent aussitôt publiée. Ne jamais déplacer un tag publié.

## Interdits

- Commiter ou afficher `android/key.properties`, une clé de signature, `.env` ou `test_server_config.json`.
- Retirer le crédit à Musly et dddevid (À propos, `NOTICE.md`, README) ou modifier `LICENSE`.
- Usage commercial ou publication sur un magasin d'applications.
- Publier l'adresse du serveur, des noms de compte ou des journaux non nettoyés.
