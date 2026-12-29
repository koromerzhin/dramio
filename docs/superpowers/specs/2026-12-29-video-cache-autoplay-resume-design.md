# Cache des URLs vidéo, lecture auto et reprise

Date : 2026-12-29
Branche : `develop`

## Objectif

1. Réutiliser les URLs vidéo déjà enregistrées en base SQLite au lieu de ré-extraire à chaque lecture, tout en se régénérant automatiquement si une URL expirée provoque une erreur de lecture.
2. Enchaîner automatiquement sur l’épisode suivant quand un épisode se termine.
3. Proposer un vrai bouton « Reprendre l’épisode N » en haut de la fiche histoire.

## Approches envisagées

- **Cache mémoire uniquement** : rapide mais perdu à la fermeture de l’app ; rejeté au profit de SQLite (déjà en place via la table `episodes`).
- **Extraire toute la liste avant de lire** : trop lent (~1,5 min+ sur Linux) ; rejeté.
- **Retenu** : lecture depuis le cache SQLite existant (`episodes.url`), résolution à la demande (cache → site) pour les épisodes manquants lors du passage au suivant, et une seule tentative de rafraîchissement d’URL en cas d’erreur du lecteur.

## Détails

### `PlayerScreen`
- Fusionne `widget.playlist` avec les épisodes déjà présents en SQLite (`DatabaseService.loadEpisodes`) et garde la liste triée par numéro (`_dedupeSort`).
- `_resolveEpisode(number)` cherche dans l’ordre : liste en mémoire → table `episodes` → `NartodramaService.extract(episodeNumber:)` (et enregistre le résultat via `EpisodeCacheService.saveOne`).
- À l’ouverture d’un épisode, son URL est enregistrée en base avant `WatchedService.markWatched` afin que l’état « vu » soit conservé même pour un épisode résolu à la volée.
- Lecture automatique : écoute `_player.stream.completed`. Si l’option est active (icône ▶ colorée dans l’AppBar, activée par défaut) et qu’un épisode suivant existe (dans la liste ou `episodeCount`), enregistre la progression puis ouvre l’épisode suivant (position 0).
- URL expirée / erreur de lecture : sur exception de `_player.open` ou premier événement `_player.stream.error`, tente une seule fois de ré-extraire une URL fraîche, la met à jour en base (`saveEpisode` préserve `watched`) et relance la lecture. Affiche un message d’erreur discret si cela échoue.
- Paramètre optionnel `episodeCount` pour savoir s’il existe un épisode suivant au-delà de ceux déjà en cache (non passé pour les playlists M3U : comportement inchangé).

### `StoryDetailScreen`
- Bouton `FilledButton.icon` « Reprendre l’épisode N (m:ss) » placé directement sous la description (remplace l’ancien simple texte en bas d’en-tête).
- `_openPlayer(ep)` mutualise l’ouverture du lecteur et recharge progression, vus et épisodes en cache au retour.
- `_resumePlayback(n)` ouvre l’épisode directement s’il est en cache, sinon le récupère d’abord (`_loadSingleEpisode`).
