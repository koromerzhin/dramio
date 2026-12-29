# AGENTS.md — showdrama

Flutter app (Linux/Windows/Android) to browse nartodrama.com dramas and play episodes without ads.

## Toolchain

- Flutter SDK 3.50.4 at `/home/koromerzhin/Applications/flutter` (not on PATH by default).
  Prefix commands with `export PATH="/home/koromerzhin/Applications/flutter/bin:$PATH"`.
- Material comes from `material_ui` (`package:material_ui/material_ui.dart`), not `flutter/material` (deprecated in this SDK).
- Verification = `flutter analyze`, `flutter test` (unit/widget tests in `test/`), `flutter build linux`. GitHub Actions CI (`.github/workflows/ci.yml`) runs analyze + test + Linux & Android debug builds on push/PR.

## Commands

```sh
export PATH="/home/koromerzhin/flutter/bin:$PATH"
flutter pub get
python3 scripts/patch_android_plugins.py   # requis pour build APK : AGP 9 refuse proguard-android.txt de flutter_inappwebview_android 1.1.3
flutter analyze
flutter build linux          # output: build/linux/x64/release/bundle/dramio
flutter run -d linux

npm run release          # release-it : incrémente pubspec.yaml (versionCode inclus), commit/tag v*, push → déclenche la release GitHub Actions
npm run release:dry      # aperçu sans rien modifier
```

## Linux build deps

`mpv-devel` (mpv.pc) + `webkit2gtk4.1` dev headers. Both required for media_kit + inappwebview.

## Architecture (lib/)

- `main.dart` — MediaKit init, MaterialApp.
- `models/episode.dart`, `models/story.dart`.
- `services/nartodrama_service.dart` — all extraction. `extract(url)` → episodes; `fetchStories()` → home catalog.
- `screens/` — home (catalog + URL input), episodes, player (media_kit).

## Extraction gotchas

- Cloudflare Turnstile: headless Chromium alone fails; Playwright (Node) succeeds. Keep this split.
- Linux: generated Playwright script written to a temp file at runtime (`_extractWithNodeRuntime` / `_fetchStoriesWithNode`), run via `node`. No committed Node file — extraction logic lives in Dart. All extraction logic lives in Dart (the historical `extract-m3u.js` CLI was removed).
- Other platforms: `HeadlessInAppWebView` (flutter_inappwebview).
- Node/Playwright/Chromium paths are hardcoded candidates in `nartodrama_service.dart` (codex runtime, retroverse node_modules, ms-playwright caches). If extraction fails with "playwright not found" / "node not found", check those candidate paths before changing logic.
- Linux extraction is slow (~1.5 min for 46 episodes); home catalog fetch ~6s.

## Branches

`main`, `develop`, `feature/*`. Push with `git push -u origin <branch>`. Private repo `koromerzhin/showdrama`.

## Conventions

- Dart formatting/lints per `analysis_options.yaml` (flutter_lints). Curly braces required in flow control.
- Image URLs from site may be relative (`/assets/...`); convert to absolute `https://nartodrama.com/...` (done in service).
