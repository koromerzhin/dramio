# showdrama — extracteur de playlists M3U

Script Node.js qui, à partir d'une URL de série sur nartodrama.com, récupère les liens directs des épisodes et génère un fichier `.m3u` (slug de la série).

## Prérequis

- Node.js
- `playwright` : `npm i playwright`
- Un navigateur Chromium : `npx playwright install chromium` (ou définir `CHROME_PATH` / `PLAYWRIGHT_PATH`)

## Utilisation

```bash
node extract-m3u.js "https://nartodrama.com/detail/watch/<slug>[/<ep>][?lang=fr-FR]" [sortie.m3u]
```

- L'épisode dans l'URL est ignoré : l'extraction commence toujours à l'épisode 1.
- Si `sortie.m3u` est omis, le fichier est nommé `<slug>.m3u`.

Exemples :

```bash
node extract-m3u.js "https://nartodrama.com/detail/watch/doublage-la-deesse-de-la-lune-est-mon-epouse-concierge/3?lang=fr-FR"
node extract-m3u.js "https://nartodrama.com/detail/watch/merry-christmas-homewrecker-my-lawyer-mom-is-coming-for-you" ma-serie.m3u
```

## Résultat

Un fichier M3U contenant les `play_url` directs (MP4) de tous les épisodes, ouvrable dans VLC/mpv.

## Remarque

Les vidéos sont sous droits d'auteur : respecter les conditions d'utilisation du site.