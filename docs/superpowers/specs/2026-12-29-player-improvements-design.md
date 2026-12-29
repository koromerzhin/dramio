# Améliorations du lecteur vidéo — design

## Objectif
Améliorer l'expérience du lecteur vidéo (`PlayerScreen`) avec trois ajouts choisis par l'utilisateur :
1. Maintenir l'écran allumé pendant la lecture.
2. Sous-titres réels du site (en ligne et hors-ligne).
3. Gestes du lecteur : double-tap ±10 s, luminosité (bord gauche), volume (bord droit), verrouillage des commandes.

## Approches considérées
- **Réutiliser `media_kit_video` (`MaterialVideoControls`)** (retenu) : `Video` active déjà `wakelock: true` par défaut, et `MaterialVideoControlsThemeData` implémente nativement `volumeGesture`, `brightnessGesture` (via `volume_controller` et `screen_brightness` déjà présents en dépendances transitives de `media_kit_video`) et `seekOnDoubleTap` avec indicateurs visuels. Zéro nouvelle dépendance.
- Écrire des gestes maison avec `VolumeController` / `ScreenBrightness` : rejeté (réinvention de code déjà fourni par la lib, risque de doublons de gestes).
- Ajouter `subtitle_url` en colonne `episodes` (DB v6) plutôt qu'une table séparée : simple, persiste avec le cache d'épisodes existant.

## Détails retenus
- **Écran allumé** : `Video(..., wakelock: true)` explicite ; `media_kit_video` libère le wakelock à la pause/sortie/dispose.
- **Sous-titres** :
  - `Episode.subtitleUrl` (`String?`), `normalizeSubtitleUrl`, `subtitleFileExtension` (`.vtt` vs `.srt`), `copyWith`.
  - DB v6 : `ALTER TABLE episodes ADD COLUMN subtitle_url TEXT` ; `saveEpisode` n'écrase pas un `subtitle_url` existant par `null`/vide ; `loadEpisodes` le lit.
  - Extraction (`nartodrama_service.dart`) : helper JS `subOf(it)` lisant `subtitle_url` puis repli sur `multi_subtitles` (liste ou map, en préférant `selected_subtitle_language`). Renvoyé sous la clé `sub` dans Node (Playwright) et WebView (complet et unitaire) et remappé en `Episode.subtitleUrl` côté Dart.
  - Hors-ligne (`OfflineDownloadService`) : après téléchargement de la vidéo, si un `subtitleUrl` est connu en base pour cet épisode, téléchargement via `NartodramaService.httpGet` (natif HttpURLConnection sur Android) dans `subtitle.srt`/`subtitle.vtt` à côté de la vidéo (`ep_<n>/`, donc supprimé automatiquement avec le dossier de l'épisode). Un échec de sous-titre ne fait jamais échouer la vidéo. Méthode `localSubtitleFileFor(storyUrl, number)`.
  - Lecture (`PlayerScreen`) : après `_player.open(...)`, attache la piste externe via `SubtitleTrack.uri(...)` (fichier local hors-ligne prioritaire sinon URL distante) sauf si `subtitleMode == 'off'`. Entrée dédiée « Sous-titres du site » dans le sélecteur de pistes (`Icons.tune`) et compatibilité avec le réglage de langue par défaut (les sous-titres internes FR/EN priment quand ils existent).
- **Gestes & verrouillage** :
  - `MaterialVideoControlsTheme` (normal et plein écran) avec `volumeGesture: true` (droite), `brightnessGesture: true` (gauche), `seekGesture: true` (horizontal), `seekOnDoubleTap: true` (10 s).
  - Verrouillage : bouton cadenas dans l'AppBar et dans `topButtonBar` des contrôles. Quand `_locked` est vrai, le builder de contrôles n'affiche plus que le bouton de déverrouillage (en haut à droite, fond translucide) et les boutons précédent/suivant de l'écran sont désactivés.

## Non-objectifs
- Pas de téléchargement de sous-titres non présents en base (pas de ré-extraction supplémentaire à chaque téléchargement hors-ligne).
- Pas de nouvelle dépendance ni de modification Kotlin.
