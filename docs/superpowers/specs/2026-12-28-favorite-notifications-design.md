# Notifications de nouveaux épisodes et récupération des épisodes à l'ajout en favori

Date : 2026-12-28

## Intention
- Savoir quand une histoire favorite a de nouveaux épisodes, y compris application fermée (choix utilisateur « Même app fermée »).
- Quand on ajoute une histoire aux favoris (étoile sur la fiche ou appui long sur une carte), récupérer et enregistrer les données des épisodes, puis afficher une notification à la fin.

## Approches considérées
1. **Natif Android WorkManager + HttpURLConnection + SQLite directe** (retenu) : tourne même app fermée, pas de moteur Flutter en tâche de fond, `HttpURLConnection` évite le bug IPv6 de `HttpClient` Dart sur Android, et `check-new-episodes` est un simple GET JSON (pas de Cloudflare).
2. Tâche de fond Flutter (`workmanager` / `flutter_background_service` packages) : plus lourd, réveille un isolate Dart et reste dépendant des limitations réseau Dart. Écarté.

## Conception
- Table `stories` : colonne `has_new_episode` (migration DB v3 → v4). Conservée par `upsertStory`. Badge vert « Nouveau » sur `StoryCard` ; remise à zéro à l'ouverture de la fiche (`markEpisodesSeen`).
- Natif Android (`MainActivity.kt`, `FavoriteChecker.kt`) :
  - Canal MethodChannel `dramio/notifications` : `requestPermission`, `showNotification`, `setBackgroundCheck(enabled, dbPath)`, `runCheckNow(dbPath)`.
  - `FavoriteChecker.check(dbPath)` lit les favoris dans `showdrama.db` (`SQLiteDatabase`), interroge `/e/rs/detail/watch/<slug>/check-new-episodes?lang=fr-FR` avec `HttpURLConnection` (timeouts 12s/15s, User-Agent mobile). Si `episode_count` était NULL, initialise sans notification ; si `current_count > episode_count`, met à jour `episode_count`, passe `has_new_episode = 1` et remonte l'entrée.
  - `WorkManager` périodique (`dramio_fav_check`, toutes les 60 min, contrainte réseau) exécute ce contrôle et envoie une notification système par nouveauté (canal `dramio_updates`).
- Dart (`NotificationService`) :
  - `init()` au lancement : demande la permission notifications (Android 13+) et programme la tâche de fond selon le réglage (activé par défaut).
  - `checkNow()` : bouton « Vérifier les favoris maintenant » dans Paramètres (utilise le natif sur Android, un fallback Dart sur Linux).
- Ajout en favori :
  - Fiche histoire : `FavoritesService.add` puis récupération des épisodes (cache ou extraction) et notification « Favori prêt » avec le nombre d'épisodes.
  - Appui long sur une carte du Catalogue : ajout favori puis récupération des épisodes en arrière-plan (`unawaited`) et notification à la fin.
- Paramètres : section Notifications avec interrupteur de la vérification en arrière-plan et bouton de vérification immédiate.

## Limites connues
- Android déclenche la tâche périodique avec une tolérance propre au système (intervalle minimum ~15 min, ici 60 min), pas à l'heure exacte.
- Si la batterie/économiseur du téléphone bride l'application, les notifications en arrière-plan peuvent être retardées.
