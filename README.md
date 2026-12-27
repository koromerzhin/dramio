# showdrama

Application Flutter (Linux, Windows, Android) pour parcourir les dramas de
[nartodrama.com](https://nartodrama.com) et regarder les épisodes directement,
sans la publicité intégrée au site.

## Fonctionnement

L'extraction se fait dans un `WebView` embarqué (pour passer le challenge
Cloudflare du site) : récupération du token `rs_ctx`, nombre d'épisodes, puis
appel de l'API `refresh-source` pour obtenir les `play_url` MP4 directs.
La lecture se fait avec `media_kit`.

## Prérequis (dev)

- Flutter SDK (stable)
- Pour Linux : `mpv` dev (`sudo dnf install mpv-devel` / `sudo apt install libmpv-dev`) + WebKitGTK 4.1
- Pour Android : Android SDK

## Lancer

```bash
flutter pub get
flutter run -d linux   # ou android, windows
```

## Extracteur CLI (historique)

Le script `extract-m3u.js` (Node + Playwright) reste disponible pour générer
des playlists M3U :

```bash
node extract-m3u.js "https://nartodrama.com/detail/watch/<slug>[/<ep>][?lang=fr-FR]" [sortie.m3u]
```

## Remarque

Les vidéos sont sous droits d'auteur : respecter les conditions d'utilisation du site.