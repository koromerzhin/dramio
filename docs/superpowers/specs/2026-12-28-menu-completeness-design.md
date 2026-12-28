# Design — Complétude du menu et des réglages

Date : 2026-12-28. Approbation utilisateur : « Fait tout cela ».

## Objectif
Rendre l’application autonome au niveau du menu : réglages de langue, catalogue, lecture, notifications, sauvegarde/restauration de la base et onglet M3U.

## Approches envisagées
- Stockage préférences via SharedPreferences (existant) + petits `ValueNotifier` dans `AppSettings` : choisi, simple, sans nouvelle dépendance.
- Export/import via sélecteur Android natif (SAF `ACTION_CREATE_DOCUMENT` / `ACTION_OPEN_DOCUMENT`) sur le MethodChannel existant `dramio/notifications` : choisi, aucune dépendance supplémentaire (contrairement à `file_picker`).

## Fonctionnalités validées
1. Paramètres : version de l’application (`getAppInfo` natif) + bouton notification de test.
2. Fréquence de vérification des nouveaux épisodes (15 / 60 / 180 / 1440 min, WorkManager `ExistingPeriodicWorkPolicy.UPDATE`).
3. Langue par défaut du site (`fr-FR` par défaut, en-US, es-ES, pt-BR, id-ID) utilisée par `NartodramaService.withDefaultLang`.
4. Taille de page du Catalogue (12 / 24 / 48 / 96).
5. Export / import de `showdrama.db` (checkpoint WAL à l’export, vérification table `stories` à l’import, fermeture/réouverture Dart).
6. Recherche locale par titre dans le Catalogue (en mémoire).
7. Tri du Catalogue (alphabétique / récent / nombre d’épisodes), via menu AppBar ou Paramètres.
8. Onglet M3U : liste les fichiers `.m3u` exportés dans Documents, lecture directe dans `PlayerScreen`, suppression confirmée.
9. Lecteur vidéo : préférences de qualité (`auto` / `hd` / `sd`) et de sous-titres (`auto` / `off` / `fr` / `en`) appliquées au chargement, plus sélecteur de pistes (`Icons.tune`) en haut du lecteur.
