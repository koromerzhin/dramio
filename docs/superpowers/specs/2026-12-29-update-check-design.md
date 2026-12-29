# Vérification de mise à jour via GitHub

## Objectif
Savoir si l'application est à jour en comparant sa version installée avec la dernière release publique publiée sur GitHub (`koromerzhin/dramio`).

## Approche choisie
- Appel `GET https://api.github.com/repos/koromerzhin/dramio/releases/latest` réutilisant `NartodramaService.httpGet(..., ajax: true)` (passe par `HttpURLConnection` natif sur Android pour éviter le blocage IPv6 de `HttpClient` Dart, et `HttpClient` sur Linux). Gratuit et sans clé API (limite 60 requêtes/heure/IP gérée par message d'erreur propre).
- Version installée lue via `package_info_plus` (fonctionne Android + Linux, remplace le fallback `'1.0.0'`).
- Comparaison pure `major.minor.patch` ignorant préfixe `v` et suffixe `+build`.

## Interface
- Au démarrage : vérification silencieuse après 3 s (`checkInBackground`), sans erreur visible hors-ligne.
- Si une version plus récente existe : bannière discrète dans le Catalogue (`ValueNotifier` `availableUpdate`), ouvrant la page GitHub de la release (`Intent.ACTION_VIEW` natif via `openUrl` / `xdg-open` sur Linux), fermable.
- Paramètres → À propos : affichage de la vraie version installée, bouton « Vérifier les mises à jour », message explicite (à jour / nouvelle version cliquable / erreur).

## Hors périmètre
- Téléchargement et installation automatique de l'APK dans l'app (renvoi vers la page de release GitHub).
