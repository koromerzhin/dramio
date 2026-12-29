# Dramio

Application Flutter (**Linux**, **Windows**, **Android**) pour parcourir les dramas de
[nartodrama.com](https://nartodrama.com) et regarder les épisodes **directement dans l’application,
sans les publicités du site**, grâce à la lecture directe des flux vidéo avec `media_kit`.

> Package Android : `fr.letoullecfr.dramio` · Dépôt : [koromerzhin/dramio](https://github.com/koromerzhin/dramio)

## Fonctionnalités

- **Catalogue hors-ligne d’abord (SQLite)** : chargé depuis la base locale, récupéré sur le site uniquement si la base est vide ou via le bouton de rafraîchissement (ou en tirant vers le bas). Tri alphabétique par défaut, filtre local par titre, tri au choix (titre, récent, nombre d’épisodes), taille de page réglable, défilement infini. Les histoires mises en favori quittent le catalogue pour n’apparaître que dans **Favoris** (une étoile les identifie).
- **Recherche multicritère** (intégrée au Catalogue) : recherche textuelle, navigation par **fournisseurs** (sections propres à chaque fournisseur et pagination infinie par section), **tags** et **genres** (listes triées alphabétiquement).
- **Fiche histoire** : image, résumé, nombre d’épisodes, tags / genres / fournisseur classés, bouton de mise à jour des données. Récupération d’un **seul épisode** à la demande ou de **tous les épisodes** en continu (mise à jour en temps réel de la liste, bouton *Stopper*). Export **M3U** automatique pour les favoris et export manuel à la demande.
- **Favoris & notifications de nouveaux épisodes** :
  - Ajouter une histoire en favori (bouton étoile ou **appui long** sur une carte) lance la récupération de ses épisodes, puis affiche une notification une fois terminée.
  - Sur Android, une vérification de fond périodique (WorkManager, 15 min à 24 h réglables) contrôle les favoris via `check-new-episodes`, **même application fermée**, et envoie une notification système en cas de nouveaux épisodes. Une pastille verte **« Nouveau »** s’affiche sur la carte jusqu’à l’ouverture de la fiche.
- **Lecteur vidéo sans pub (`media_kit` / mpv)** : lecture des flux HLS (`.m3u8`) et MP4 directs, choix automatique ou manuel de la **qualité** (HD / SD) et des **sous-titres** (auto, off, FR, EN), sélecteur de pistes vidéo/audio/sous-titres pendant la lecture, reprise de progression, marquage des épisodes vus.
- **Partage d’une histoire** : bouton Partager sur la fiche (QR code au format Android App Link HTTPS `https://koromerzhin.github.io/dramio/s/?slug=<slug>` reconnu par les scanners et ouvert directement dans Dramio, envoi du lien App Link, ou adresse web nartodrama classique). Les liens `dramio://story/<slug>` restent aussi acceptés. L’icône lien sur l’écran d’accueil permet d’ouvrir un lien reçu.
- **Onglet M3U** : liste les playlists `.m3u` exportées, permet de les supprimer et de lire directement leurs épisodes dans le lecteur.
- **Paramètres complets** :
  - Thème : système (suit le téléphone, par défaut), clair ou sombre.
  - Site & catalogue : langue par défaut du site (`fr-FR` par défaut), taille de page, ordre de tri.
  - Lecteur : qualité préférée et sous-titres par défaut.
  - Notifications : interrupteur de vérification en arrière-plan, fréquence, bouton « Vérifier les favoris maintenant » et notification de test.
  - Sauvegarde : export / restauration de la base SQLite vers un fichier `.db` (via le sélecteur de fichiers Android), et vidage sélectif (favoris, historique, cache des épisodes, progression, ou base complète).
  - À propos : numéro de version et build.

### Gestes pris en charge

- **Tirer vers le bas** : rafraîchir catalogue, favoris, récents, fiche histoire, listes de tags / genres / fournisseurs.
- **Glisser gauche / droite sur la barre de navigation du bas** : changer d’onglet principal (idem par glissement sur le contenu de Favoris, Récents, Paramètres). Sur une fiche histoire, glisser vers la droite revient en arrière.
- **Appui long sur une carte** : ajouter / retirer des favoris directement depuis les grilles.
- **Défilement en bas de liste** : charger automatiquement les histoires / épisodes suivants.

## Comment fonctionne l’extraction

Le site protège ses pages par Cloudflare Turnstile et résout les sources vidéo via une API interne :

- **Linux** : un script Node/Playwright est généré à la volée par le code Dart et exécuté avec Chromium headless. Il lit d’abord les URLs déjà intégrées dans la page (`episodeItemsRaw` : `play_url` / `direct_play_url`), puis, si nécessaire, récupère le jeton `rs_ctx` et interroge `refresh-source` selon le protocole exact du site (déverrouillage du gate de pubs en tête, respect des codes 429 et des erreurs transitoires).
- **Android / autres plateformes** : `flutter_inappwebview` (`HeadlessInAppWebView`) ouvre la page pour lire `episodeItemsRaw` / appeler `refresh-source` ; les appels JSON et la résolution des redirections `/search/import` passent par une couche réseau native (`HttpURLConnection` via MethodChannel) afin d’éviter les problèmes de résolution IPv6.

Lecture vidéo uniquement à partir des liens directs obtenus : aucune publicité du lecteur web n’est jouée.

## Données locales

- Base **SQLite** nommée **`showdrama.db`**, située dans le dossier de données de l’application (`app_flutter/showdrama.db` sur Android, dossier Documents sous Linux). Le nom de fichier a été conservé lors du renommage de l’application en Dramio pour préserver les données existantes.
- Tables principales : `stories` (avec `is_favorite`, `episode_count`, `has_new_episode`, `detail_loaded`), `episodes`, `progress`, `recents`, `taxonomy` et `story_taxonomy`.
- Initialisation desktop via `sqflite_common_ffi`, native Android via `sqflite`.

## Prérequis (développement)

- **Flutter SDK 3.50.4** (channel stable). L’interface utilise le package `material_ui` (`package:material_ui/material_ui.dart`), pas `flutter/material`.
- **Linux** : `libmpv-dev` et `libwebkit2gtk-4.1-dev` (Fedora : `mpv-devel`, `webkit2gtk4.1-devel`), plus `clang`, `cmake`, `ninja-build`, `pkg-config`, `libgtk-3-dev`, ainsi que `node` + Playwright/Chromium (chemins candidats configurés dans `nartodrama_service.dart`) pour l’extraction.
- **Android** : Android SDK, Java 17 (Gradle), appareil avec Android SDK supporté par Flutter. Les builds APK release sont signés avec la clé de release de Dramio (voir « Signature Android »).

```bash
# Sur le PC de développement :
export PATH="/home/koromerzhin/Applications/flutter/bin:$PATH"
flutter pub get
```

## Lancer et vérifier

```bash
flutter analyze
flutter test
flutter run -d linux      # ou -d android, -d windows
```

## Compiler les binaires

```bash
# Linux release → build/linux/x64/release/bundle/dramio
flutter build linux --release

# APK Android release → build/app/outputs/flutter-apk/app-release.apk
flutter build apk --release

# AppImage Linux → build/dramio-linux-x86_64.AppImage
bash scripts/build_appimage.sh
```

> L’AppImage embarque le bundle Flutter et `libmpv.so.2` ; il nécessite tout de même WebKitGTK 4.1 installé sur la machine cible (utilisé par `flutter_inappwebview`).

## CI et Releases GitHub

Deux workflows GitHub Actions sont configurés dans `.github/workflows/` :

- **`ci.yml`** : à chaque push sur `main`, `develop`, `feature/*`, `fix/*` et sur les Pull Requests, lance `flutter analyze`, `flutter test`, un build Linux release et un build APK debug.
- **`release.yml`** : déclenché par un tag `v*` (ou manuellement via *workflow_dispatch*). Lance les tests, compile l’APK release signée avec la clé de production et l’AppImage Linux, vérifie la signature, puis :
  - joint automatiquement à la **GitHub Release** `dramio-android-release.apk`, `dramio-linux-x86_64.AppImage` et `dramio-linux-x64.tar.gz` en cas de tag ;
  - téléverse ces fichiers en artefacts téléchargeables pour les lancements manuels.

### Signature Android (release)

- **Keystore local** : `~/.android/dramio-release.jks` (alias `dramio`, RSA 4096). Ses paramètres (mot de passe, chemin) sont lus depuis `android/key.properties` — ce fichier et les `*.jks`/`*.keystore` sont ignorés par git et ne doivent **jamais** être commités.
- **Minification R8 désactivée en release** : `isMinifyEnabled = false` dans `build.gradle.kts` (R8 supprimait des classes Room/WorkManager provoquant un crash au lancement de l'APK release).
- **CI GitHub Actions** : `release.yml` reconstruit `key.properties` à partir des secrets GitHub `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_PASSWORD` et `KEY_ALIAS` avant `flutter build apk --release`.
- **Sans `android/key.properties`** : un build release local retombe sur la signature debug (confort développement). La CI release, elle, utilise toujours la vraie clé.
- **Sauvegarde indispensable** : conserve précieusement le fichier `.jks` et son mot de passe (`android/key.properties`). Sans cette clé, impossible de publier une mise à jour qui s’installe par-dessus l’application existante.
- **Migration depuis une version signée debug** : le certificat release diffère du certificat debug. Sur un téléphone où Dramio est déjà installé en version debug, il faut **désinstaller l’ancienne application avant d’installer la version signée release** (fais d’abord une sauvegarde de la base via *Paramètres → Sauvegarde* puis restaure-la après réinstallation).
- **App Links** : les deux empreintes (debug et release) sont déclarées dans `assetlinks.json` sur `koromerzhin.github.io`, donc les QR codes / liens HTTPS ouvrent bien l’application dans les deux cas.

### Créer une release avec `release-it`

`release-it` est installé comme dépendance de développement npm (`package.json`), configuré dans `.release-it.json` avec le plugin local `scripts/release-it-pubspec.mjs` qui gère la ligne `version: x.y.z+build` de `pubspec.yaml` (le `+build` sert de `versionCode` Android).

```bash
npm install              # première fois uniquement (installe release-it)
npm run release:dry      # aperçu sans rien modifier
npm run release          # incrémente pubspec.yaml, commit + tag vX.Y.Z, puis push
```

Au push du tag `vX.Y.Z` sur GitHub, `release.yml` compile et publie automatiquement les fichiers de la release. Aucun token GitHub local n’est requis : la création de la release sur GitHub est déléguée à GitHub Actions.

## Structure du code (`lib/`)

- `main.dart` — initialisation `media_kit`, `AppSettings`, `NotificationService`, splash screen, thème.
- `main_screen.dart` — coque principale à 5 onglets : Catalogue (recherche unifiée locale + site dans une seule barre, et sous-onglets Tags, Genres et Fournisseurs), Favoris, Récents, M3U, Paramètres.
- `models/` — `story.dart`, `episode.dart`, `catalog.dart`.
- `services/` — `database_service.dart` (SQLite + sauvegarde), `nartodrama_service.dart` (extraction catalogue, détails, sections fournisseurs, épisodes, résolution d’URL), `notification_service.dart`, `app_settings.dart`, services favoris / progression / épisodes vus / cache.
- `screens/` — vues catalogue (`home_screen.dart`), recherche (`search_screen.dart`), favoris, récents, détail histoire, lecteur (`player_screen.dart`), playlists M3U (`m3u_screen.dart`), paramètres (`settings_screen.dart`).
- `widgets/` — `story_card.dart` (carte + grille adaptative), navigation.

## Remarque

Les vidéos sont sous droits d’auteur : respecter les conditions d’utilisation de [nartodrama.com](https://nartodrama.com) et la législation en vigueur. Cette application est un client non officiel et n’est pas affiliée au site.

## Licence

Dramio est distribué sous licence **GPL-3.0-only** — voir le fichier [LICENSE](LICENSE).

Client indépendant non affilié à `nartodrama.com` : l’application dépend d’un service réseau tiers (`NonFreeNet`).
