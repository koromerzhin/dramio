# Product

<!-- impeccable:product-schema 1 -->

## Platform

adaptive

## Users

Primary user: the developer themselves, personal use — watching dramas without ads on their own devices. Secondary audiences not confirmed.

## Product Purpose

Browse dramas from nartodrama.com and play episodes directly, without the ads embedded in the site. Success means opening the app, picking a story, and watching an episode with no friction and no advertising.

## Positioning

Multi-platform: one app for Linux, Windows, and Android, instead of relying on the website.

## Operating Context

Used on desktop (Linux primary, Windows) and Android. Playback happens in a media player (media_kit). Extraction runs against a Cloudflare-protected site, so it must use Playwright (Linux) or an embedded WebView (other platforms). Catalog browsing replaces pasting URLs.

## Capabilities and Constraints

- Extraction bypasses Cloudflare Turnstile via Playwright (Linux) / HeadlessInAppWebView (others); headless Chromium alone fails.
- Direct MP4 `play_url` obtained from the site's `refresh-source` API after fetching an `rs_ctx` token.
- Video playback via media_kit.
- No automated tests; verification is `flutter analyze` + `flutter build linux`.
- Extraction is slow (~1.5 min for 46 episodes; ~6 s for the home catalog).
- Node/Playwright/Chromium paths are hardcoded candidates in `lib/services/nartodrama_service.dart`.
- `extract-m3u.js` is reference-only; extraction logic lives in Dart.

## Brand Commitments

Name: ShowDrama. No logo, palette, or voice guidelines established yet.

## Evidence on Hand

- README.md (usage, prerequisites).
- `lib/` source (Flutter app).
- Private GitHub repo `koromerzhin/showdrama`.

## Product Principles

- Ad-free direct playback is the core promise.
- Extraction must survive Cloudflare; do not regress to headless Chromium.
- Multi-platform parity: Linux, Windows, Android.
- Prefer browsing over pasting URLs.

## Accessibility & Inclusion

Viewing at a distance (large text, high contrast) for couch/TV-style watching. Keyboard/mouse navigation on desktop.
