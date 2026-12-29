# Soumission de Dramio au catalogue officiel F-Droid

Ce dossier contient tout ce qu’il faut pour proposer Dramio (`fr.letoullecfr.dramio`) au dépôt officiel F-Droid via une Merge Request sur GitLab (`fdroid/fdroiddata`).

## Ce qui a été préparé dans ce dépôt

- `LICENSE` : licence **GPL-3.0-only** (texte officiel FSF). Vérifié compatible avec les licences de toutes les dépendances Dart (`MIT`, `BSD-2/3-Clause`, `Apache-2.0`, `ISC`, `MPL-2.0`).
- `fastlane/metadata/android/` : titre, descriptions courtes (< 80 caractères) et longues (`en-US` et `fr-FR`), icône 512×512 et `changelogs/` correspondant aux `versionCode`. F-Droid lit automatiquement ces fichiers depuis le dépôt source (ils s’affichent sur la fiche de l’application dans F-Droid).
- `packaging/fdroid/fr.letoullecfr.dramio.yml` : la recette F-Droid à copier dans `fdroiddata`.

## Pourquoi la recette pointe sur `v0.2.0` et pas `v0.1.0`

F-Droid **recompile l’application depuis le commit du tag** indiqué dans `Builds`. Le tag `v0.1.0` (`266fab2`) ne contient pas encore le fichier `LICENSE`. Il faut donc publier une première release qui inclut la licence (et idéalement les métadonnées Fastlane) avant de soumettre la recette.

La recette préparée attend donc `versionName: 0.2.0`, `versionCode: 3` (ce que produit `release-it` pour `0.2.0` : version `0.2.0+3`).

## Étape 1 — Fusionner et créer la release `v0.2.0`

Depuis le dépôt principal, une fois cette branche fusionnée dans `main` :

```sh
# sur main à jour, contenant LICENSE et packaging/fdroid/
npm run release -- 0.2.0 --ci
git rev-parse v0.2.0^{commit}
```

Cela incrémente `pubspec.yaml` en `0.2.0+3`, crée le commit de release, le tag annoté `v0.2.0` et le pousse (ce qui déclenche aussi `release.yml` sur GitHub).

## Étape 2 — Préparer le fichier pour `fdroiddata`

1. Créer un compte sur **GitLab.com** (F-Droid n’utilise pas GitHub).
2. Forker **`https://gitlab.com/fdroid/fdroiddata`** (bouton Fork).
3. Dans votre fork GitLab :
   - créer une branche `fr.letoullecfr.dramio` ;
   - créer le fichier `metadata/fr.letoullecfr.dramio.yml` ;
   - copier-coller le contenu de `packaging/fdroid/fr.letoullecfr.dramio.yml` de ce dépôt (sans ajouter de commentaires en tête, F-Droid le demande).

Remplacez ensuite `commit: v0.2.0` par l’empreinte hexadécimale complète du commit du tag :

```sh
# exemple avec le SHA retourné par git rev-parse v0.2.0^{commit} :
sed -i "s/commit: v0.2.0/commit: <SHA_COMPLET>/g" metadata/fr.letoullecfr.dramio.yml
```

(Vous pouvez aussi faire l’édition directement dans l’interface web GitLab.)

## Étape 3 — Tester la recette avant d’ouvrir la Merge Request

### Avec la CI GitLab de votre fork (recommandé, gratuit)

- Poussez le commit sur la branche de votre fork : une pipeline `fdroiddata` démarre automatiquement et vérifie la syntaxe, les licences et tente le build avec `fdroidserver`.
- Corrigez en modifiant le fichier dans votre fork jusqu’à ce que la pipeline soit verte.

### En local (optionnel, plus lourd)

Nécessite Docker ou une VM Linux pour un environnement propre :

```sh
pip install git+https://gitlab.com/fdroid/fdroidserver.git
git clone https://gitlab.com/<votre_pseudo>/fdroiddata.git
cd fdroiddata
cp /chemin/vers/packaging/fdroid/fr.letoullecfr.dramio.yml metadata/
fdroid readmeta                 # vérifie que le YAML est bien formé
fdroid lint fr.letoullecfr.dramio
fdroid build --on-server fr.letoullecfr.dramio:3   # nécessite Docker (buildserver)
```

## Étape 4 — Ouvrir la Merge Request

- Depuis votre fork GitLab : **Merge requests → New merge request** vers `fdroid/fdroiddata` (branche cible `master`).
- Titre conseillé : `New app: Dramio`.
- Dans la description : lien vers le dépôt GitHub, licence (`GPL-3.0-only`), mention que l’application dépend de `nartodrama.com` (d’où `AntiFeatures: NonFreeNet`), et préciser l’usage réel / les utilisateurs actuels.

## Points à anticiper pendant la revue F-Droid

1. **Ancienneté publique (6 mois) ou utilisateurs prouvés** : la politique F-Droid demande 6 mois de développement public *sauf* si l’application a déjà des utilisateurs ou si l’auteur maintient déjà des applications F-Droid. Précisez les faits (releases publiques, utilisateurs réels).
2. **Droits d’auteur / marques** : la politique interdit les applications portant atteinte aux droits tiers. Un client pour un site de streaming dramatiques est soumis à l’appréciation des relecteurs. La décision finale leur appartient ; être refusé ne coûte rien et on peut répondre aux objections.
3. **`AntiFeatures: NonFreeNet`** : obligatoire ici, car Dramio dépend d’un service réseau non libre. Affiche un bandeau d’avertissement sur la fiche F-Droid, ce n’est **pas** un motif de refus automatique.
4. **Signature de l’APK** : par défaut F-Droid compile et signe avec **sa propre clé**. Conséquences :
   - les utilisateurs installant depuis F-Droid ne pourront pas installer par-dessus votre APK signé avec votre clé (`~/.android/dramio-release.jks`) sans désinstaller d’abord (et inversement) ;
   - les **App Links** (`https://koromerzhin.github.io/dramio/s/?slug=...`) nécessiteraient d’ajouter l’empreinte SHA-256 du certificat de F-Droid dans `assetlinks.json` de `koromerzhin.github.io` (sinon Android proposera le choix d’application ou ouvrira la page web de secours, qui redirige via `dramio://` vers l’app).
   - Pour éviter cela à terme, F-Droid accepte les **builds reproductibles** (`binary: https://github.com/koromerzhin/dramio/releases/download/v%v/dramio-android-release.apk` dans le bloc `Builds`) qui livrent votre propre APK signé si l’APK compilé par F-Droid est identique au vôtre. C’est une optimisation à proposer plus tard, pas nécessaire pour une première soumission.

## Mises à jour suivantes (après acceptation)

La recette contient :

```yaml
AutoUpdateMode: Version
UpdateCheckMode: Tags
UpdateCheckData: 'pubspec.yaml|version:\s.+\+(\d+)|.|version:\s(.+)\+'
```

C’est la syntaxe officielle F-Droid pour les applications Flutter dont `pubspec.yaml` est à la racine. À chaque nouveau tag `vX.Y.Z` (avec `version: X.Y.Z+N` dans `pubspec.yaml`), le bot F-Droid détecte automatiquement la nouvelle version, ajoute un bloc `Builds` et lance le build.

N’oubliez pas que le script `python3 scripts/patch_android_plugins.py` est indispensable à chaque build release Android tant que `flutter_inappwebview_android` `1.1.3` n’est pas mis à jour sur pub.dev.

## Merge Request ouverte

MR officielle soumise : https://gitlab.com/fdroid/fdroiddata/-/merge_requests/64878
Fork : https://gitlab.com/koromerzhin/fdroiddata (branche `dramio`).
