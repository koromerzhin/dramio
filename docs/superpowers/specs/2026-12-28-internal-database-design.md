# Design: base de données interne (SQLite)

Date: 2026-12-28
Branche: feature/internal-database (non mergée)

## Intent
Remplacer le stockage fragmenté (SharedPreferences JSON) par une base SQLite interne afin de récupérer rapidement les histoires et épisodes, conserver toutes les données texte et l'URL vidéo de chaque épisode avec son état vu/non vu.

## Goals
- Une seule source de vérité locale pour stories, épisodes, état vu, progression, favoris, récents.
- Accès rapide par URL (clé primaire) sans parser de JSON.
- Migration automatique des données existantes (SharedPreferences) au premier lancement.
- Pas de perte de données utilisateur.

## Non-goals
- Pas de synchronisation cloud.
- Pas de recherche full-text avancée (LIKE suffit pour l'instant).
- Pas de chiffrement.

## Approaches considered
1. Fichier JSON unique — rejeté : pas de requêtes ciblées, réécriture complète à chaque modif.
2. SQLite via sqflite — retenu : requêtes par URL, transactions, migration simple.
3. Garder SharedPreferences — rejeté : fragmenté, pas de schéma.

## Schema
```sql
CREATE TABLE stories (
  url TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  image_url TEXT,
  description TEXT,
  tags TEXT,            -- JSON array
  episode_count INTEGER,
  is_favorite INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL
);
CREATE TABLE episodes (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  story_url TEXT NOT NULL,
  number INTEGER NOT NULL,
  title TEXT,
  url TEXT NOT NULL,    -- fichier vidéo
  watched INTEGER NOT NULL DEFAULT 0,
  UNIQUE(story_url, number),
  FOREIGN KEY(story_url) REFERENCES stories(url) ON DELETE CASCADE
);
CREATE TABLE progress (
  story_url TEXT PRIMARY KEY,
  episode_number INTEGER NOT NULL,
  position_seconds INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL,
  FOREIGN KEY(story_url) REFERENCES stories(url) ON DELETE CASCADE
);
CREATE TABLE recents (
  story_url TEXT PRIMARY KEY,
  viewed_at INTEGER NOT NULL,
  FOREIGN KEY(story_url) REFERENCES stories(url) ON DELETE CASCADE
);
```

## Migration
Au premier ouverture de la DB, lire les clés SharedPreferences existantes (favorites, watched, progress, episode_cache, recents) et insérer. Marquer un flag `db_migrated_v1` pour ne pas répéter. Garder SharedPreferences en lecture seule pendant une version pour sécurité.

## Services refactor
- `DatabaseService` singleton : open, migrate, CRUD.
- `FavoritesService`, `WatchedService`, `ProgressService`, `EpisodeCacheService` deviennent des wrappers fins autour de `DatabaseService` pour garder les écrans inchangés.
- `NartodramaService` inchangé (extraction) ; les résultats sont persistés via les services.

## Error handling
- Toute opération DB dans try/catch ; en cas d'échec, fallback mémoire et log.
- Migration idempotente.

## Verification
- `flutter analyze` puis `flutter build linux` (et apk).
- Test manuel : favoriser une histoire, charger épisodes, fermer/rouvrir app, vérifier données présentes et état vu.

## Open
- Choix final de la version sqflite (à fixer au moment du pub get).
