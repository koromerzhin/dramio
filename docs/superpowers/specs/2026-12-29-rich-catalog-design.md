# Catalogue enrichi — conception (2026-12-29)

## Objectif
Passer le Catalogue d'une vingtaine d'histoires de page d'accueil à plusieurs milliers d'histoires locales complètes du site, avec leurs genres, affiches et nombre d'épisodes, et permettre de filtrer par genre.

## Approches considérées
1. **Pages locales `/genre/<slug>?page=N` en HTTP simple** (retenue) : pages SSR sans challenge Cloudflare, 24 histoires par page paginées sans fin, cartes avec `data-watch-url` `/detail/watch/<slug>` direct (sans redirection `/search/import` limitée à 20/min), titre, affiche, badge `Ép N` (vérifié égal au `Total DB` de la fiche) et liens `/genre/...` multiples.
2. Fournisseurs `/search/import` via `sections` : écarté comme source principale car URLs d'import à redirection limitées en débit (20/min) et non résolvables en masse.

## Implémentation
- `NartodramaService.parseCatalogCards(html)` : parseur pur (cartes `/detail/watch/` uniquement, titre `data-movie-title`, `img.poster` absolue, `episode-badge` `Ép N`, genres mappés via `GenreMapper.slugs`).
- `NartodramaService.fetchLocalCatalog(pagesPerGenre: 10)` : 22 genres canoniques (genre `Adult` exclu car contenu pornographique explicite sur le site) × 10 pages, concurrence 4, 150 ms entre lots, fusion par URL, persistance progressive par genre dans SQLite ; protégé contre les appels concurrents.
- `DatabaseService.upsertCatalogCards` : une seule transaction par lot, préserve `description`, `is_favorite`, `detail_loaded`, `has_new_episode` et union des tags ; `updated_at` conservé pour les histoires déjà connues ; remplit `taxonomy` et `story_taxonomy` (genres et tags). Expose `getStoryGenresMap()` et `getLinkedGenres()`.
- `HomeScreen` : lit toujours la base en premier (rechargement silencieux débouncé sur `changeNotifier`), lance l'import riche quand la base est vide ou sur refresh/tirer-pour-rafraîchir, barre de puces de filtre par genre (« Tous » + genres présents), bandeau de progression non bloquant.
- `StoryCard` : badge `Ép N` en bas à droite de l'affiche quand le nombre d'épisodes est connu.
