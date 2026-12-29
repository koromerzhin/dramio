# Téléchargement hors-ligne d’épisodes

## Approche retenue
- **Fichiers vidéo téléchargés nativement sur Android** (`OfflineDownloader.kt`, `HttpURLConnection`, flux HLS `.m3u8` localisés : playlist + segments + clés AES + `init`) et en Dart `HttpClient` sur Linux/Windows. Pas de package externe.
- **SQLite (version 5)** : table `downloads(story_url, number, file_path, size_bytes, created_at)` pour retrouver instantanément le fichier hors-ligne sans se connecter au site.
- **Lecteur** : `PlayerScreen` ouvre automatiquement le fichier local (`file://...`) quand il existe, y compris pour la lecture automatique de l’épisode suivant. Si le fichier local est illisible, repli sur l’URL distante.
- **UI** :
  - Fiche histoire : bouton de téléchargement par épisode avec barre de progression et bouton d’annulation ; badge vert « Téléchargé » (clic pour supprimer).
  - Paramètres → Données : ouvrir la vue « Téléchargements hors-ligne » (liste groupée, taille totale, lecture, suppression) ou vider tous les téléchargements.

## Limites assumées
- Téléchargement actif tant que le processus de l’application n’est pas tué (pas de WorkManager pour les vidéos volumineuses).
- Les pistes audio séparées référencées par `#EXT-X-MEDIA:AUDIO` ne sont pas fusionnées dans le flux HLS local ; les MP4 directs (majoritaires) n’ont pas cette limite.
