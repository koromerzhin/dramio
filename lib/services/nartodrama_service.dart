import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../models/catalog.dart';
import '../models/episode.dart';
import '../models/story.dart';
import 'app_settings.dart';
import 'database_service.dart';
import 'genre_mapper.dart';

class NartodramaService {
  static void _failMainFrameError<T>(
    Completer<T> completer,
    WebResourceRequest request,
    WebResourceError error,
  ) {
    if (request.isForMainFrame != false && !completer.isCompleted) {
      completer.completeError(Exception('WebView error: ${error.description}'));
    }
  }

  // Empêche les requêtes prefetch refresh-source lancées par le JS de la page de
  // provoquer des verrous anti-spam (429 refresh_source_in_progress) côté serveur.
  static WebResourceResponse? _blockPrefetchResponse(String url) {
    if (url.contains('/refresh-source') && !url.contains('app_req=1')) {
      return WebResourceResponse(
        contentType: 'application/json',
        contentEncoding: 'utf-8',
        statusCode: 200,
        reasonPhrase: 'OK',
        headers: const {'Access-Control-Allow-Origin': '*'},
        data: Uint8List.fromList(
          utf8.encode('{"ok":false,"message":"prefetch_disabled"}'),
        ),
      );
    }
    return null;
  }

  // Sur mobile, charge une page minimaliste du domaine pour obtenir l'origine
  // (évite Cloudflare sur la home) puis appelle les endpoints JSON via le stack
  // réseau Android/WebView (gère l'IPv4 quand Dart HttpClient échoue en IPv6).
  static Future<dynamic> _fetchJsonWithWebView(String url) async {
    final completer = Completer<dynamic>();
    HeadlessInAppWebView? headless;
    headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(
        url: WebUri('https://nartodrama.com/robots.txt'),
      ),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        userAgent: 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
      ),
      onLoadStop: (controller, uri) async {
        if (completer.isCompleted) return;
        final js =
            '''
        (function() {
          var xhr = new XMLHttpRequest();
          xhr.open('GET', ${jsonEncode(url)}, false);
          xhr.setRequestHeader('X-Requested-With', 'XMLHttpRequest');
          xhr.withCredentials = true;
          xhr.send();
          return xhr.responseText;
        })();
        ''';
        try {
          final raw = await controller.evaluateJavascript(source: js);
          final decoded = raw is String ? jsonDecode(raw) : raw;
          completer.complete(decoded);
        } catch (e) {
          completer.completeError(e);
        }
      },
      onReceivedError: (controller, request, error) =>
          _failMainFrameError(completer, request, error),
    );
    await headless.run();
    try {
      return await completer.future.timeout(const Duration(seconds: 45));
    } finally {
      await headless.dispose();
    }
  }

  static const String defaultLang = 'fr-FR';

  // Garantit la langue par défaut choisie dans les réglages sur les URLs de nartodrama.com.
  static String withDefaultLang(String url, {String? lang}) {
    final uri = Uri.parse(url);
    if (!uri.host.contains('nartodrama.com')) return url;
    final params = Map<String, String>.from(uri.queryParameters)
      ..['lang'] = lang ?? AppSettings.instance.siteLang.value;
    return uri.replace(queryParameters: params).toString();
  }

  // Résout les redirections (ex: /search/import?... -> /detail/watch/...) pour obtenir
  // l'URL finale contenant le slug d'épisodes.
  static const MethodChannel _nativeChannel = MethodChannel(
    'dramio/notifications',
  );

  static Future<String> resolveUrl(String rawUrl) async {
    final target = withDefaultLang(rawUrl);
    if (target.contains('/detail/watch/')) return target;
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final resolved = await _nativeChannel.invokeMethod<String>(
          'resolveUrl',
          {'url': target},
        );
        if (resolved != null && resolved.isNotEmpty) return resolved;
      } catch (_) {}
      return target;
    }
    try {
      final client = HttpClient();
      final req = await client.getUrl(Uri.parse(target));
      final res = await req.close();
      await res.drain();
      client.close();
      return withDefaultLang(
        res.redirects.isNotEmpty
            ? res.redirects.last.location.toString()
            : target,
      );
    } catch (_) {
      return target;
    }
  }

  static Process? _runningExtract;

  static void cancelExtract() => _runningExtract?.kill();

  static Future<List<Episode>> extract(
    String seriesUrl, {
    int? episodeNumber,
    void Function(int done, int total)? onProgress,
    void Function(Episode)? onEpisode,
  }) async {
    final resolved = await resolveUrl(seriesUrl);
    if (!kIsWeb && Platform.isLinux) {
      return _extractWithNodeRuntime(
        resolved,
        episodeNumber: episodeNumber,
        onProgress: onProgress,
        onEpisode: onEpisode,
      );
    }
    return _extractWithWebView(resolved, episodeNumber: episodeNumber);
  }

  // ---------- Linux : extraction via Playwright (runtime Node) ----------
  // Pas de fichier externe : le script est généré à la volée par l'app.
  static Future<List<Episode>> _extractWithNodeRuntime(
    String seriesUrl, {
    int? episodeNumber,
    void Function(int done, int total)? onProgress,
    void Function(Episode)? onEpisode,
  }) async {
    final tmp = Directory.systemTemp.createTempSync('showdrama_');
    final scriptPath = '${tmp.path}/extract.js';

    final script = r'''
const fs = require('fs');
const PLAYWRIGHT_CANDIDATES = [
  process.env.PLAYWRIGHT_PATH,
  '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright',
  '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules/playwright',
];
let pw = null;
for (const c of PLAYWRIGHT_CANDIDATES) { if (!c) continue; try { pw = require(c); break; } catch(e) {} }
if (!pw) { try { pw = require('playwright'); } catch(e) {} }
if (!pw) { console.error('playwright not found'); process.exit(1); }
const { chromium: chr } = pw;
const exeCandidates = [
  process.env.CHROME_PATH,
  '/home/koromerzhin/.cache/ms-playwright/chromium-1254/chrome-linux64/chrome',
  '/home/koromerzhin/.cache/ms-playwright/chromium-1248/chrome-linux64/chrome',
  '/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser',
];
let exe = null;
for (const c of exeCandidates) { if (c && fs.existsSync(c)) { exe = c; break; } }
const input = process.argv[2];
const u = new URL(input);
const m = u.pathname.match(/\/detail\/watch\/([^/]+)/);
const slug = decodeURIComponent(m[1]);
const lang = u.searchParams.get('lang') || 'fr-FR';
const origin = u.origin;

function parseEmbeddedItems(html) {
  const m = html.match(/const episodeItemsRaw\s*=\s*(\[[^\n]*\]);/);
  if (!m) return [];
  try { return JSON.parse(m[1]); } catch (e) { return []; }
}
function extractToken(html) {
  const m = html.match(/refreshSourceContextToken\s*=\s*"([^"]+)"/);
  if (m) return m[1];
  const i = html.indexOf('eyJtb3ZpZV9pZCI');
  if (i < 0) return '';
  let j = i;
  while (j < html.length && !'"&<> '.includes(html[j])) j++;
  return html.slice(i, j);
}
function subOf(it) {
  if (!it) return '';
  if (typeof it.subtitle_url === 'string' && it.subtitle_url.trim()) return it.subtitle_url.trim();
  const ms = it.multi_subtitles;
  if (!ms) return '';
  const lang = String(it.selected_subtitle_language || '').toLowerCase();
  if (Array.isArray(ms)) {
    const pick = (lang ? ms.find(x => String(x.lang || x.language || x.code || x.label || '').toLowerCase() === lang) : null) || ms[0];
    if (!pick) return '';
    return typeof pick === 'string' ? pick : (pick.url || pick.src || '');
  }
  if (typeof ms === 'object') {
    const keys = Object.keys(ms);
    if (lang && typeof ms[it.selected_subtitle_language] === 'string') return ms[it.selected_subtitle_language];
    for (const k of keys) { if (typeof ms[k] === 'string' && ms[k]) return ms[k]; }
  }
  return '';
}
async function fetchPlayUrl(context, apiUrl) {
  try {
    const sep = apiUrl.indexOf('?') >= 0 ? '&' : '?';
    const res = await context.request.get(apiUrl + sep + 'app_req=1', { headers: { Accept: 'application/json' }, timeout: 65000 });
    const st = res.status();
    const d = await res.json().catch(() => ({}));
    if (st === 200 && d && d.play_url) return { url: d.play_url, sub: subOf(d) };
    return { error: (d && d.message) || ('HTTP ' + st), status: st, retryAfter: Number(d && d.retry_after_seconds) || 0 };
  } catch (e) { return { error: 'timeout', status: 0, retryAfter: 0 }; }
}
async function gateUnlock(page) {
  try {
    const html = await page.content();
    const m = html.match(/adsGateUnlockToken\s*=\s*"([^"]+)"/);
    if (!m) return;
    await page.evaluate(async (tok) => {
      const csrf = (window.ndCsrfHeaders && window.ndCsrfHeaders()) || {};
      await fetch('/player/ads/gate-unlock', { method: 'POST', credentials: 'same-origin', headers: Object.assign({ 'Content-Type': 'application/json', 'X-Requested-With': 'XMLHttpRequest' }, csrf), body: JSON.stringify({ token: tok }) });
    }, m[1]);
  } catch (e) {}
}

const single = process.argv[3] ? parseInt(process.argv[3], 10) : null;
(async () => {
  const browser = await chr.launch({ headless: true, ...(exe ? { executablePath: exe } : {}) });
  try {
    const context = await browser.newContext({ userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36', locale: lang });
    await context.addInitScript(() => { try { window.close = function() {}; } catch (e) {} });
    const page = await context.newPage();
    context.on('page', (p) => { if (p !== page) p.close().catch(() => {}); });
    page.setDefaultTimeout(20000);
    const startUrl = `${origin}/detail/watch/${slug}/${single || 1}?lang=${encodeURIComponent(lang)}`;
    await page.goto(startUrl, { waitUntil: 'domcontentloaded', timeout: 45000 });
    await page.waitForTimeout(single ? 3000 : 6000);
    await page.evaluate(() => { try { if (window.Swal) window.Swal.close(); } catch (e) {} document.querySelectorAll('.swal2-container').forEach(e => e.remove()); }).catch(() => {});
    const html = await page.content();
    const items = parseEmbeddedItems(html);
    if (single) {
      const hit = items.find(x => Number(x.route_episode_number || x.number) === single && (x.play_url || x.direct_play_url));
      if (hit) { console.log(JSON.stringify([{ ep: single, url: hit.play_url || hit.direct_play_url, sub: subOf(hit) }])); return; }
      const token = extractToken(html);
      if (!token) { console.error('EPISODE_ERROR token not found'); console.log('[]'); return; }
      await gateUnlock(page);
      // Close page so site prefetch doesn't trigger backend anti-storm locks (429).
      await page.close().catch(() => {});
      const apiUrl = `${origin}/e/rs/detail/watch/${slug}/${single}/refresh-source?lang=${encodeURIComponent(lang)}&rs_ctx=${encodeURIComponent(token)}&force=1`;
      const t0 = Date.now();
      let lastErr = 'réponse vide';
      let transient = 0;
      while (Date.now() - t0 < 110000) {
        const r = await fetchPlayUrl(context, apiUrl);
        if (r && r.url) { console.log(JSON.stringify([{ ep: single, url: r.url, sub: r.sub || '' }])); return; }
        lastErr = (r && r.error) || lastErr;
        if (r && r.status === 429) {
          const wait = Math.max(2000, (r.retryAfter || 3) * 1000);
          await new Promise(res => setTimeout(res, Math.min(wait, Math.max(1000, 110000 - (Date.now() - t0)))));
          continue;
        }
        if (r && (r.error === 'stream_temporarily_unavailable' || r.status === 0 || r.status >= 500)) {
          transient++;
          const backoff = Math.min(20000, 10000 * Math.pow(2, Math.min(transient - 1, 2)));
          await new Promise(res => setTimeout(res, Math.min(backoff, Math.max(500, 110000 - (Date.now() - t0)))));
          continue;
        }
        break;
      }
      console.error('EPISODE_ERROR', lastErr);
      console.log('[]');
      return;
    }
    const all = [];
    for (const it of items) {
      const n = Number(it.route_episode_number || it.number);
      const pu = it.play_url || it.direct_play_url;
      if (n > 0 && pu) {
        all.push({ ep: n, url: pu, sub: subOf(it) });
        console.log('EPISODE ' + JSON.stringify({ ep: n, url: pu, sub: subOf(it) }));
      }
    }
    if (all.length < items.length || items.length === 0) {
      const token = extractToken(html);
      if (!token) { console.log(JSON.stringify(all)); return; }
      await gateUnlock(page);
      let total = items.length;
      const countUrl = `${origin}/e/rs/detail/watch/${slug}/check-new-episodes?lang=${encodeURIComponent(lang)}`;
      try {
        const t = await page.evaluate(async (u) => { const r = await fetch(u, { credentials: 'include', headers: { Accept: 'application/json' } }); const d = await r.json(); return d.current_count || d.new_count || d.api_count || 0; }, countUrl);
        if (t) total = t;
      } catch (e) {}
      const have = new Set(all.map(x => x.ep));
      const missing = [];
      for (let ep = 1; ep <= total; ep++) { if (!have.has(ep)) missing.push(ep); }
      if (missing.length > 0) {
        await page.exposeFunction('reportEpisode', (item) => { all.push(item); console.log('EPISODE ' + JSON.stringify(item)); });
        await page.exposeFunction('reportProgress', (done, tot) => { console.error('PROGRESS', done, tot); });
        try {
          await page.evaluate(async ({origin, slug, lang, token, missing, total}) => {
            for (const ep of missing) {
              const apiUrl = `${origin}/e/rs/detail/watch/${slug}/${ep}/refresh-source?lang=${encodeURIComponent(lang)}&rs_ctx=${encodeURIComponent(token)}&force=1`;
              try {
                const res = await fetch(apiUrl, { credentials: 'include', cache: 'no-store', headers: { Accept: 'application/json' } });
                const d = await res.json();
                if (d && d.play_url) { try { await window.reportEpisode({ ep, url: d.play_url, sub: (d.subtitle_url || '') }); } catch (e) {} }
              } catch (e) {}
              try { await window.reportProgress(ep, total); } catch (e) {}
              await new Promise(r => setTimeout(r, 200));
            }
          }, { origin, slug, lang, token, missing, total });
        } catch (e) { console.error('PARTIAL ' + String(e).slice(0, 120)); }
      }
    }
    console.log(JSON.stringify(all));
  } finally {
    await browser.close().catch(() => {});
  }
})();
''';

    await File(scriptPath).writeAsString(script);
    final node = await _findNode();
    final proc = await Process.start(
      node,
      [scriptPath, seriesUrl, if (episodeNumber != null) '$episodeNumber'],
      environment: {
        'NODE_PATH': [
          '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules',
          '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules',
        ].join(':'),
      },
    );
    _runningExtract = proc;
    final stdoutLines = <String>[];
    final stdoutSub = proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.startsWith('EPISODE ')) {
            final e = jsonDecode(line.substring(8)) as Map<String, dynamic>;
            onEpisode?.call(
              Episode(
                number: (e['ep'] as num).toInt(),
                url: e['url'] as String,
                subtitleUrl: normalizeSubtitleUrl(e['sub']),
              ),
            );
          } else if (line.trim().isNotEmpty) {
            stdoutLines.add(line);
          }
        });
    final stderrCompleter = Completer<void>();
    final stderrBuffer = StringBuffer();
    proc.stderr.transform(utf8.decoder).listen((chunk) {
      stderrBuffer.write(chunk);
      for (final line in chunk.split('\n')) {
        final parts = line.trim().split(RegExp(r'\s+'));
        if (parts.length >= 3 && parts[0] == 'PROGRESS') {
          final done = int.tryParse(parts[1]);
          final total = int.tryParse(parts[2]);
          if (done != null && total != null) onProgress?.call(done, total);
        }
      }
    }, onDone: () => stderrCompleter.complete());
    int exitCode;
    try {
      exitCode = await proc.exitCode.timeout(
        Duration(seconds: episodeNumber != null ? 135 : 600),
      );
    } on TimeoutException {
      proc.kill();
      _runningExtract = null;
      throw Exception(
        episodeNumber != null
            ? 'Épisode $episodeNumber : délai de récupération dépassé'
            : 'Extraction : délai de récupération dépassé',
      );
    }
    await stderrCompleter.future;
    await stdoutSub.cancel();
    final stdout = stdoutLines.join('\n');
    _runningExtract = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
    if (exitCode != 0) {
      throw Exception('Extraction échouée: ${stderrBuffer.toString()}');
    }

    final decoded = jsonDecode(stdout) as List;
    if (decoded.isEmpty && episodeNumber != null) {
      final msg = RegExp(r'EPISODE_ERROR (.+)')
          .firstMatch(stderrBuffer.toString())
          ?.group(1);
      if (msg != null) throw Exception('Épisode $episodeNumber : $msg');
    }
    return decoded
        .map(
          (e) => Episode(
            number: (e['ep'] as num).toInt(),
            url: e['url'] as String,
            subtitleUrl: normalizeSubtitleUrl(e['sub']),
          ),
        )
        .toList();
  }

  static Future<String> _findNode() async {
    for (final cand in [
      'node',
      '/usr/bin/node',
      '/usr/local/bin/node',
      '/home/koromerzhin/.nvm/versions/node/v26.15.1/bin/node',
    ]) {
      try {
        final r = await Process.run(cand, ['--version']);
        if (r.exitCode == 0) return cand;
      } catch (_) {}
    }
    throw Exception('Node.js introuvable');
  }

  // ---------- Autres plateformes : WebView ----------
  static Future<List<Episode>> _extractWithWebView(
    String seriesUrl, {
    int? episodeNumber,
  }) async {
    final uri = Uri.parse(seriesUrl);
    final m = RegExp(r'/detail/watch/([^/]+)').firstMatch(uri.path);
    if (m == null) {
      throw Exception('URL invalide : chemin /detail/watch/{slug} attendu');
    }
    final slug = Uri.decodeComponent(m.group(1)!);
    final lang = uri.queryParameters['lang'] ?? 'fr-FR';
    if (episodeNumber != null) {
      return _extractSingleEpisodeWithWebView(slug, lang, episodeNumber);
    }
    final origin = '${uri.scheme}://${uri.host}';
    final startUrl =
        '$origin/detail/watch/$slug/1?lang=${Uri.encodeComponent(lang)}';

    final completer = Completer<List<Episode>>();
    HeadlessInAppWebView? headless;

    headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(startUrl)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
      ),
      shouldInterceptRequest: (controller, request) async =>
          _blockPrefetchResponse(request.url.toString()),
      onLoadStop: (controller, url) async {
        if (completer.isCompleted) return;
        await Future.delayed(const Duration(seconds: 6));
        if (completer.isCompleted) return;

        final js =
            r'''
  const html = document.documentElement.outerHTML;
  const origin = location.origin;
  const slugVal = __SLUG__;
  const langVal = __LANG__;
  let items = [];
  const m = html.match(/const episodeItemsRaw\s*=\s*(\[[^\n]*\]);/);
  if (m) { try { items = JSON.parse(m[1]); } catch (e) {} }
  const results = [];
function subOf(it) {
  if (!it) return '';
  if (typeof it.subtitle_url === 'string' && it.subtitle_url.trim()) return it.subtitle_url.trim();
  const ms = it.multi_subtitles;
  if (!ms) return '';
  const lang = String(it.selected_subtitle_language || '').toLowerCase();
  if (Array.isArray(ms)) {
    const pick = (lang ? ms.find(x => String(x.lang || x.language || x.code || x.label || '').toLowerCase() === lang) : null) || ms[0];
    if (!pick) return '';
    return typeof pick === 'string' ? pick : (pick.url || pick.src || '');
  }
  if (typeof ms === 'object') {
    const keys = Object.keys(ms);
    if (lang && typeof ms[it.selected_subtitle_language] === 'string') return ms[it.selected_subtitle_language];
    for (const k of keys) { if (typeof ms[k] === 'string' && ms[k]) return ms[k]; }
  }
  return '';
}
  for (const it of items) {
    const n = Number(it.route_episode_number || it.number);
    const pu = it.play_url || it.direct_play_url;
    if (n > 0 && pu) results.push({ ep: n, url: pu, sub: subOf(it) });
  }
  if (results.length > 0 && results.length >= items.length) {
    return JSON.stringify({ total: items.length, results });
  }
  const tm = html.match(/refreshSourceContextToken\s*=\s*"([^"]+)"/);
  let token = tm ? tm[1] : '';
  if (!token) {
    const i = html.indexOf('eyJtb3ZpZV9pZCI');
    if (i < 0) return JSON.stringify({ error: 'token not found' });
    let j = i;
    while (j < html.length && !'"&<> '.includes(html[j])) j++;
    token = html.slice(i, j);
  }
  const gm = html.match(/adsGateUnlockToken\s*=\s*"([^"]+)"/);
  if (gm) {
    try {
      const csrf = (window.ndCsrfHeaders && window.ndCsrfHeaders()) || {};
      await fetch('/player/ads/gate-unlock', { method: 'POST', credentials: 'same-origin', headers: Object.assign({ 'Content-Type': 'application/json', 'X-Requested-With': 'XMLHttpRequest' }, csrf), body: JSON.stringify({ token: gm[1] }) });
    } catch (e) {}
  }
  let total = items.length || 0;
  const countUrl = origin + '/e/rs/detail/watch/' + encodeURIComponent(slugVal) + '/check-new-episodes?lang=' + encodeURIComponent(langVal);
  try { const cr = await fetch(countUrl, { credentials: 'include', headers: { Accept: 'application/json' } }); const cj = await cr.json(); total = cj.current_count || cj.new_count || cj.api_count || total; } catch (e) {}
  if (!total) return JSON.stringify({ error: 'no episode count' });
  const have = new Set(results.map(r => r.ep));
  for (let ep = 1; ep <= total; ep++) {
    if (have.has(ep)) continue;
    const apiUrl = origin + '/e/rs/detail/watch/' + encodeURIComponent(slugVal) + '/' + ep + '/refresh-source?lang=' + encodeURIComponent(langVal) + '&rs_ctx=' + encodeURIComponent(token) + '&force=1';
    for (let a = 0; a < 2; a++) {
      const ctrl = new AbortController();
      const timer = setTimeout(() => ctrl.abort(), 10000);
      try {
        const r = await fetch(apiUrl, { credentials: 'include', cache: 'no-store', signal: ctrl.signal, headers: { Accept: 'application/json' } });
        const data = await r.json();
        if (data && data.play_url) { results.push({ ep: ep, url: data.play_url, sub: subOf(data) }); break; }
      } catch (e) {} finally { clearTimeout(timer); }
      await new Promise(r => setTimeout(r, 500));
    }
  }
  return JSON.stringify({ total: total, results: results });
'''
                .replaceAll('__SLUG__', jsonEncode(slug))
                .replaceAll('__LANG__', jsonEncode(lang));

        try {
          final res = await controller.callAsyncJavaScript(functionBody: js);
          final raw = res?.value;
          final decoded = raw is String ? jsonDecode(raw) : raw;
          if (decoded is Map && decoded['error'] != null) {
            completer.completeError(Exception(decoded['error'].toString()));
            return;
          }
          if (decoded is! Map || decoded['results'] is! List) {
            completer.completeError(
              Exception('Extraction invalide: res.error=${res?.error}'),
            );
            return;
          }
          final list = (decoded['results'] as List).map((e) {
            final m2 = e as Map;
            return Episode(
              number: (m2['ep'] as num).toInt(),
              url: m2['url'] as String,
              subtitleUrl: normalizeSubtitleUrl(m2['sub']),
            );
          }).toList();
          completer.complete(list);
        } catch (e) {
          completer.completeError(e);
        }
      },
      onReceivedError: (controller, request, error) =>
          _failMainFrameError(completer, request, error),
    );

    await headless.run();
    try {
      return await completer.future.timeout(const Duration(minutes: 5));
    } finally {
      await headless.dispose();
    }
  }

  static Future<List<Episode>> _extractSingleEpisodeWithWebView(
    String slug,
    String lang,
    int episodeNumber,
  ) async {
    final origin = 'https://nartodrama.com';
    String lastError = 'vide';
    for (int outer = 0; outer < 1; outer++) {
      HeadlessInAppWebView? headless;
      final completer = Completer<Map<String, dynamic>>();
      try {
        headless = HeadlessInAppWebView(
          initialUrlRequest: URLRequest(
            url: WebUri(
              '$origin/detail/watch/$slug/$episodeNumber?lang=${Uri.encodeComponent(lang)}',
            ),
          ),
          initialSettings: InAppWebViewSettings(
            javaScriptEnabled: true,
            userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
          ),
          shouldInterceptRequest: (controller, request) async =>
              _blockPrefetchResponse(request.url.toString()),
          onLoadStop: (controller, url) async {
            if (completer.isCompleted) return;
            await Future.delayed(const Duration(seconds: 3));
            if (completer.isCompleted) return;
            final js =
                r'''
  const html = document.documentElement.outerHTML;
  const origin = location.origin;
  const slugVal = __SLUG__;
  const langVal = __LANG__;
  const epNum = __EP__;
  let items = [];
  const m = html.match(/const episodeItemsRaw\s*=\s*(\[[^\n]*\]);/);
  if (m) { try { items = JSON.parse(m[1]); } catch (e) {} }
function subOf(it) {
  if (!it) return '';
  if (typeof it.subtitle_url === 'string' && it.subtitle_url.trim()) return it.subtitle_url.trim();
  const ms = it.multi_subtitles;
  if (!ms) return '';
  const lang = String(it.selected_subtitle_language || '').toLowerCase();
  if (Array.isArray(ms)) {
    const pick = (lang ? ms.find(x => String(x.lang || x.language || x.code || x.label || '').toLowerCase() === lang) : null) || ms[0];
    if (!pick) return '';
    return typeof pick === 'string' ? pick : (pick.url || pick.src || '');
  }
  if (typeof ms === 'object') {
    const keys = Object.keys(ms);
    if (lang && typeof ms[it.selected_subtitle_language] === 'string') return ms[it.selected_subtitle_language];
    for (const k of keys) { if (typeof ms[k] === 'string' && ms[k]) return ms[k]; }
  }
  return '';
}
  const hit = items.find(x => Number(x.route_episode_number || x.number) === epNum && (x.play_url || x.direct_play_url));
  if (hit) return JSON.stringify({ url: hit.play_url || hit.direct_play_url, sub: subOf(hit) });
  const tm = html.match(/refreshSourceContextToken\s*=\s*"([^"]+)"/);
  let token = tm ? tm[1] : '';
  if (!token) {
    const i = html.indexOf('eyJtb3ZpZV9pZCI');
    if (i < 0) return JSON.stringify({ error: 'token not found' });
    let j = i;
    while (j < html.length && !'"&<> '.includes(html[j])) j++;
    token = html.slice(i, j);
  }
  const gm = html.match(/adsGateUnlockToken\s*=\s*"([^"]+)"/);
  if (gm) {
    try {
      const csrf = (window.ndCsrfHeaders && window.ndCsrfHeaders()) || {};
      await fetch('/player/ads/gate-unlock', { method: 'POST', credentials: 'same-origin', headers: Object.assign({ 'Content-Type': 'application/json', 'X-Requested-With': 'XMLHttpRequest' }, csrf), body: JSON.stringify({ token: gm[1] }) });
    } catch (e) {}
  }
  const apiUrl = origin + '/e/rs/detail/watch/' + encodeURIComponent(slugVal) + '/' + epNum + '/refresh-source?lang=' + encodeURIComponent(langVal) + '&rs_ctx=' + encodeURIComponent(token) + '&force=1&app_req=1';
  const t0 = Date.now();
  let lastErr = 'reponse vide';
  let transient = 0;
  while (Date.now() - t0 < 95000) {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 60000);
    try {
      const r = await fetch(apiUrl, { credentials: 'include', cache: 'no-store', signal: ctrl.signal, headers: { Accept: 'application/json' } });
      const data = await r.json().catch(() => ({}));
      if (r.status === 200 && data && data.play_url) return JSON.stringify({ url: data.play_url, sub: subOf(data) });
      lastErr = (data && data.message) || ('HTTP ' + r.status);
      if (r.status === 429) {
        const wait = Math.max(2000, (Number(data.retry_after_seconds) || 3) * 1000);
        await new Promise(res => setTimeout(res, Math.min(wait, Math.max(500, 95000 - (Date.now() - t0)))));
        continue;
      }
      if (lastErr === 'stream_temporarily_unavailable' || r.status >= 500) {
        transient++;
        const backoff = Math.min(20000, 10000 * Math.pow(2, Math.min(transient - 1, 2)));
        await new Promise(res => setTimeout(res, Math.min(backoff, Math.max(500, 95000 - (Date.now() - t0)))));
        continue;
      }
      break;
    } catch (e) {
      lastErr = 'timeout';
      await new Promise(res => setTimeout(res, 2000));
    } finally { clearTimeout(timer); }
  }
  return JSON.stringify({ error: lastErr });
'''
                    .replaceAll('__SLUG__', jsonEncode(slug))
                    .replaceAll('__LANG__', jsonEncode(lang))
                    .replaceAll('__EP__', '$episodeNumber');
            try {
              final res = await controller.callAsyncJavaScript(
                functionBody: js,
              );
              final raw = res?.value;
              final decoded = raw is String ? jsonDecode(raw) : raw;
              completer.complete(
                decoded is Map
                    ? Map<String, dynamic>.from(decoded)
                    : <String, dynamic>{'error': 'reponse invalide'},
              );
            } catch (e) {
              completer.completeError(e);
            }
          },
          onReceivedError: (controller, request, error) =>
              _failMainFrameError(completer, request, error),
        );
        await headless.run();
        final result = await completer.future.timeout(
          const Duration(seconds: 115),
        );
        final u = result['url'] as String?;
        if (u != null && u.isNotEmpty) {
          return [
            Episode(
              number: episodeNumber,
              url: u,
              subtitleUrl: normalizeSubtitleUrl(result['sub']),
            ),
          ];
        }
        lastError = (result['error'] ?? 'vide').toString();
      } catch (e) {
        lastError = e.toString();
      } finally {
        try {
          await headless?.dispose();
        } catch (_) {}
      }
      await Future.delayed(const Duration(seconds: 2));
    }
    throw Exception('Épisode $episodeNumber : $lastError');
  }

  // ---------- Catalogue des histoires (page d'accueil) ----------
  static Future<CatalogData> fetchStories() async {
    if (!kIsWeb && Platform.isLinux) {
      return _fetchStoriesWithNode();
    }
    return _fetchStoriesWithWebView();
  }

  static Future<CatalogData> _fetchStoriesWithNode() async {
    final tmp = Directory.systemTemp.createTempSync('showdrama_stories_');
    final scriptPath = '${tmp.path}/stories.js';
    final script = r'''
const fs = require('fs');
const PLAYWRIGHT_CANDIDATES = [
  process.env.PLAYWRIGHT_PATH,
  '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright',
  '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules/playwright',
];
let pw = null;
for (const c of PLAYWRIGHT_CANDIDATES) { if (!c) continue; try { pw = require(c); break; } catch(e) {} }
if (!pw) { try { pw = require('playwright'); } catch(e) {} }
if (!pw) { console.error('playwright not found'); process.exit(1); }
const { chromium: chr } = pw;
const exeCandidates = [
  process.env.CHROME_PATH,
  '/home/koromerzhin/.cache/ms-playwright/chromium-1254/chrome-linux64/chrome',
  '/home/koromerzhin/.cache/ms-playwright/chromium-1248/chrome-linux64/chrome',
  '/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser',
];
let exe = null;
for (const c of exeCandidates) { if (c && fs.existsSync(c)) { exe = c; break; } }
const origin = 'https://nartodrama.com';
function abs(u) { if (!u) return ''; if (u.startsWith('http')) return u; if (u.startsWith('/')) return origin + u; return u; }
function genericDesc(title) { return title + '. Plateforme gratuite pour dramas courts et mini-séries avec sous-titres français sur Narto Drama.'; }
(async () => {
  const browser = await chr.launch({ headless: true, ...(exe ? { executablePath: exe } : {}) });
  const context = await browser.newContext({ userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36', locale: 'fr-FR' });
  const page = await context.newPage();
  for (let __a=0; __a<3; __a++) { try { await page.goto(origin + '/?lang=fr-FR', { waitUntil: 'domcontentloaded', timeout: 90000 }); break; } catch (__e) { if (__a===2) throw __e; await page.waitForTimeout(2000); } }
  await page.waitForTimeout(6000);
  const html = await page.content();
  const seen = new Set();
  const stories = [];
  // Hero carousel (descriptions réelles)
  const heroRe = /nd-hero-card[\s\S]*?nd-hero-title[^>]*>([^<]*)[\s\S]*?nd-hero-desc[^>]*>([^<]*)[\s\S]*?href="([^"]*detail\/watch[^"]*)"/g;
  // Fallback: parse via regex on full html
  const heroTitleRe = /class="nd-hero-title"[^>]*>([^<]+)</g;
  const heroDescRe = /class="nd-hero-desc"[^>]*>([^<]+)</g;
  const heroLinkRe = /href="(https?:\/\/nartodrama\.com\/detail\/watch[^"]+)"/g;
  const heroImgRe = /class="nd-hero-art"[^>]*src="([^"]+)"/g;
  const titles = [...html.matchAll(/class="nd-hero-title"[^>]*>([^<]+)</g)].map(m=>m[1].trim());
  const descs = [...html.matchAll(/class="nd-hero-desc"[^>]*>([^<]+)</g)].map(m=>m[1].trim());
  const links = [...html.matchAll(/href="(https?:\/\/nartodrama\.com\/detail\/watch[^"]+)"/g)].map(m=>m[1]);
  const imgs = [...html.matchAll(/class="nd-hero-art"[^>]*src="([^"]+)"/g)].map(m=>m[1]);
  // hero items are first N (5) of each array aligned
  const heroCount = Math.min(titles.length, descs.length, imgs.length);
  // links array may include more; take first heroCount distinct detail links
  const heroLinks = [];
  for (const l of links) { if (!heroLinks.includes(l)) heroLinks.push(l); if (heroLinks.length >= heroCount) break; }
  for (let i = 0; i < heroCount; i++) {
    const url = heroLinks[i] || '';
    if (!url || seen.has(url)) continue;
    seen.add(url);
    stories.push({ title: titles[i], image: abs(imgs[i]), url: url, description: descs[i] });
  }
  // Main list via JSON-LD
  const ldRegex = /<script[^>]*type="application\/ld\+json"[^>]*>(.*?)<\/script>/gs;
  let m;
  while ((m = ldRegex.exec(html)) !== null) {
    try {
      const d = JSON.parse(m[1]);
      if (d && d['@type']==='CollectionPage' && d.mainEntity && d.mainEntity.itemListElement) {
        for (const it of d.mainEntity.itemListElement) {
          const url = it.url;
          if (!url || seen.has(url)) continue;
          seen.add(url);
          const title = (it.name || '').trim();
          stories.push({ title, image: abs(it.image), url, description: genericDesc(title) });
        }
      }
    } catch(e){}
  }
  function labels(re) {
    const out = []; let x;
    while ((x = re.exec(html)) !== null) {
      const t = x[1].replace(/^#/,'').trim();
      if (t && !out.includes(t)) out.push(t);
    }
    return out;
  }
  const genres = labels(/href="[^"]*\/genre\/[^"]*"[^>]*>([^<]+)</g);
  const tags = labels(/href="[^"]*\/tag\/[^"]*"[^>]*>([^<]+)</g);
  const providers = labels(/class="nd-pv-opt-name"[^>]*>([^<]+)</g);
  function norm(t){ return String(t||'').normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase().replace(/[^a-z0-9]/g,'').replace(/^doublage/,''); }
  function dec(t){ return String(t||'').replace(/&amp;/g,'&').replace(/&#39;|&apos;/g,"'").replace(/&quot;/g,'"').trim(); }
  const byNorm = new Map();
  for (const s of stories) { const k = norm(s.title); if (k && !byNorm.has(k)) byNorm.set(k, s.url); }
  const storyGenres = {};
  const storyProviders = {};
  function addMeta(url, kind, val) {
    if (!url || !val) return;
    const map = kind === 'provider' ? storyProviders : storyGenres;
    const arr = map[url] || (map[url] = []);
    if (!arr.includes(val)) arr.push(val);
  }
  for (const c of html.match(/<article class="nd-hero-card"[\s\S]*?<\/article>/g) || []) {
    const link = c.match(/href="(https?:\/\/nartodrama\.com\/detail\/watch[^"]+)"/);
    const facts = c.match(/class="nd-hero-facts"[^>]*>([\s\S]*?)<\/p>/);
    if (!link || !facts) continue;
    for (const g of [...facts[1].matchAll(/<span>([^<]+)<\/span>/g)].map(m => dec(m[1]))) {
      if (!/^Ép\s*\d+/i.test(g)) addMeta(abs(link[1]), 'genre', g);
    }
  }
  for (const c of html.match(/<article class="card provider-search-card"[\s\S]*?<\/article>/g) || []) {
    const tm = c.match(/<h3 class="title"[^>]*>([\s\S]*?)<\/h3>/);
    if (!tm) continue;
    const url = byNorm.get(norm(dec(tm[1].replace(/<[^>]+>/g,''))));
    if (!url) continue;
    const pm = c.match(/class="provider-badge">([^<]+)</);
    if (pm) addMeta(url, 'provider', dec(pm[1]));
    for (const gm of c.matchAll(/class="card-genre-chip">([^<]+)</g)) addMeta(url, 'genre', dec(gm[1]));
  }
  console.log(JSON.stringify({ stories, tags, genres, providers, storyGenres, storyProviders }));
  await browser.close();
})();
''';
    await File(scriptPath).writeAsString(script);
    final node = await _findNode();
    final result = await Process.run(
      node,
      [scriptPath],
      environment: {
        'NODE_PATH': [
          '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules',
          '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules',
        ].join(':'),
      },
    );
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
    if (result.exitCode != 0) {
      throw Exception('Catalogue échoué: ${result.stderr}');
    }
    final decoded = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    return CatalogData(
      stories: (decoded['stories'] as List)
          .map(
            (e) => Story(
              title: e['title'] as String,
              imageUrl: e['image'] as String,
              url: e['url'] as String,
              description: e['description'] as String?,
            ),
          )
          .toList(),
      tags: (decoded['tags'] as List?)?.cast<String>() ?? const [],
      genres: (decoded['genres'] as List?)?.cast<String>() ?? const [],
      providers: (decoded['providers'] as List?)?.cast<String>() ?? const [],
      storyGenres: _stringMapList(decoded['storyGenres']),
      storyProviders: _stringMapList(decoded['storyProviders']),
    );
  }

  static Map<String, List<String>> _stringMapList(dynamic raw) => (raw is Map)
      ? raw.map(
          (k, v) => MapEntry(
            k as String,
            (v as List?)?.cast<String>() ?? const <String>[],
          ),
        )
      : const {};

  static Future<CatalogData> _fetchStoriesWithWebView() async {
    final completer = Completer<CatalogData>();
    HeadlessInAppWebView? headless;
    headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(
        url: WebUri('https://nartodrama.com/?lang=fr-FR'),
      ),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
      ),
      onLoadStop: (controller, url) async {
        if (completer.isCompleted) return;
        await Future.delayed(const Duration(seconds: 6));
        if (completer.isCompleted) return;
        final js = r'''
(function() {
  function abs(u){ if(!u) return ''; if(u.startsWith('http')) return u; if(u.startsWith('/')) return 'https://nartodrama.com'+u; return u; }
  function genericDesc(t){ return t + '. Plateforme gratuite pour dramas courts et mini-séries avec sous-titres français sur Narto Drama.'; }
  const seen = new Set();
  const stories = [];
  // hero
  const titles = Array.from(document.querySelectorAll('.nd-hero-title')).map(e=>e.textContent.trim());
  const descs = Array.from(document.querySelectorAll('.nd-hero-desc')).map(e=>e.textContent.trim());
  const imgs = Array.from(document.querySelectorAll('.nd-hero-art')).map(e=>e.getAttribute('src'));
  const heroLinks = [];
  document.querySelectorAll('a[href*="detail/watch"]').forEach(a=>{ if(!heroLinks.includes(a.href)) heroLinks.push(a.href); });
  const heroCount = Math.min(titles.length, descs.length, imgs.length);
  const hl = heroLinks.slice(0, heroCount);
  for (let i=0;i<heroCount;i++){
    const url = hl[i] || '';
    if(!url || seen.has(url)) continue;
    seen.add(url);
    stories.push({title: titles[i], image: abs(imgs[i]), url: url, description: descs[i]});
  }
  // main list via JSON-LD
  document.querySelectorAll('script[type="application/ld+json"]').forEach(s=>{
    try {
      const d = JSON.parse(s.textContent);
      if (d && d['@type']==='CollectionPage' && d.mainEntity && d.mainEntity.itemListElement) {
        d.mainEntity.itemListElement.forEach(it=>{
          const url = it.url;
          if(!url || seen.has(url)) return;
          seen.add(url);
          const title = (it.name||'').trim();
          stories.push({title: title, image: abs(it.image), url: url, description: genericDesc(title)});
        });
      }
    } catch(e){}
  });
  function labels(re){ const out=[]; let x; while((x=re.exec(document.documentElement.outerHTML))!==null){ const t=x[1].replace(/^#/,'').trim(); if(t && !out.includes(t)) out.push(t); } return out; }
  const genres = labels(/href="[^"]*\/genre\/[^"]*"[^>]*>([^<]+)</g);
  const tags = labels(/href="[^"]*\/tag\/[^"]*"[^>]*>([^<]+)</g);
  const providers = labels(/class="nd-pv-opt-name"[^>]*>([^<]+)</g);
  const html = document.documentElement.outerHTML;
  function norm(t){ return String(t||'').normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase().replace(/[^a-z0-9]/g,'').replace(/^doublage/,''); }
  function dec(t){ return String(t||'').replace(/&amp;/g,'&').replace(/&#39;|&apos;/g,"'").replace(/&quot;/g,'"').trim(); }
  const byNorm = new Map();
  for (const s of stories) { const k = norm(s.title); if (k && !byNorm.has(k)) byNorm.set(k, s.url); }
  const storyGenres = {};
  const storyProviders = {};
  function addMeta(url, kind, val) {
    if (!url || !val) return;
    const map = kind === 'provider' ? storyProviders : storyGenres;
    const arr = map[url] || (map[url] = []);
    if (!arr.includes(val)) arr.push(val);
  }
  for (const c of html.match(/<article class="nd-hero-card"[\s\S]*?<\/article>/g) || []) {
    const link = c.match(/href="(https?:\/\/nartodrama\.com\/detail\/watch[^"]+)"/);
    const facts = c.match(/class="nd-hero-facts"[^>]*>([\s\S]*?)<\/p>/);
    if (!link || !facts) continue;
    for (const g of [...facts[1].matchAll(/<span>([^<]+)<\/span>/g)].map(m => dec(m[1]))) {
      if (!/^Ép\s*\d+/i.test(g)) addMeta(abs(link[1]), 'genre', g);
    }
  }
  for (const c of html.match(/<article class="card provider-search-card"[\s\S]*?<\/article>/g) || []) {
    const tm = c.match(/<h3 class="title"[^>]*>([\s\S]*?)<\/h3>/);
    if (!tm) continue;
    const url = byNorm.get(norm(dec(tm[1].replace(/<[^>]+>/g,''))));
    if (!url) continue;
    const pm = c.match(/class="provider-badge">([^<]+)</);
    if (pm) addMeta(url, 'provider', dec(pm[1]));
    for (const gm of c.matchAll(/class="card-genre-chip">([^<]+)</g)) addMeta(url, 'genre', dec(gm[1]));
  }
  return JSON.stringify({ stories, tags, genres, providers, storyGenres, storyProviders });
})();
''';
        try {
          final raw = await controller.evaluateJavascript(source: js);
          final decoded = raw is String ? jsonDecode(raw) : raw;
          if (decoded is! Map) {
            completer.completeError(Exception('Catalogue vide (null)'));
            return;
          }
          final list = (decoded['stories'] as List)
              .map(
                (e) => Story(
                  title: e['title'] as String,
                  imageUrl: e['image'] as String,
                  url: e['url'] as String,
                  description: e['description'] as String?,
                ),
              )
              .toList();
          completer.complete(
            CatalogData(
              stories: list,
              tags: (decoded['tags'] as List?)?.cast<String>() ?? const [],
              genres: (decoded['genres'] as List?)?.cast<String>() ?? const [],
              providers:
                  (decoded['providers'] as List?)?.cast<String>() ?? const [],
              storyGenres: _stringMapList(decoded['storyGenres']),
              storyProviders: _stringMapList(decoded['storyProviders']),
            ),
          );
        } catch (e) {
          completer.completeError(e);
        }
      },
      onReceivedError: (controller, request, error) =>
          _failMainFrameError(completer, request, error),
    );
    await headless.run();
    try {
      final stories = await completer.future.timeout(
        const Duration(minutes: 2),
      );
      return stories;
    } finally {
      await headless.dispose();
    }
  }

  // ---------- HTTP simple (sans WebView/Playwright) ----------
  // Sur Linux HttpClient fonctionne ; sur Android on passe par HttpURLConnection
  // natif pour éviter l'échec IPv6 (errno 101) de Dart.
  static Future<String?> httpGet(
    String url, {
    bool ajax = false,
    String? cookie,
  }) async {
    try {
      if (!kIsWeb && Platform.isLinux) {
        final client = HttpClient();
        client.connectionTimeout = const Duration(seconds: 12);
        try {
          final req = await client
              .getUrl(Uri.parse(url))
              .timeout(const Duration(seconds: 12));
          req.headers.set(
            HttpHeaders.userAgentHeader,
            'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
          );
          req.headers.set(
            HttpHeaders.acceptHeader,
            ajax ? 'application/json' : 'text/html,application/xhtml+xml',
          );
          if (ajax) req.headers.set('X-Requested-With', 'XMLHttpRequest');
          if (cookie != null && cookie.isNotEmpty) {
            req.headers.set(HttpHeaders.cookieHeader, cookie);
          }
          final res = await req.close().timeout(const Duration(seconds: 20));
          final bytes = await res
              .fold<List<int>>([], (a, b) => a..addAll(b))
              .timeout(const Duration(seconds: 20));
          if (res.statusCode >= 200 && res.statusCode < 300) {
            return utf8.decode(bytes);
          }
          return null;
        } finally {
          client.close(force: true);
        }
      }
      return await _nativeChannel
          .invokeMethod<String>('httpGet', {
            'url': url,
            'ajax': ajax,
            'cookie': cookie,
          })
          .timeout(const Duration(seconds: 25));
    } catch (_) {
      return null;
    }
  }

  // Cookie anti-bot `nd_ck` posé normalement par un petit script JS du site.
  static String? _ndCkCookie;

  static String _toBase36(int n) {
    const chars = '0123456789abcdefghijklmnopqrstuvwxyz';
    if (n == 0) return '0';
    final buf = StringBuffer();
    var v = n;
    while (v > 0) {
      buf.write(chars[v % 36]);
      v ~/= 36;
    }
    return buf.toString().split('').reversed.join();
  }

  /// GET HTML avec gestion du cookie JS `nd_ck` (évite l'écran « Checking your browser »).
  static Future<String?> httpGetHtml(String url) async {
    String? last;
    for (var attempt = 0; attempt < 4; attempt++) {
      final body = await httpGet(url, cookie: _ndCkCookie);
      if (body != null) last = body;
      if (body != null &&
          body.length < 10000 &&
          body.contains('document.cookie="nd_ck="')) {
        final rand = math.Random();
        final suffix = List.generate(8, (_) {
          const alphabet = 'abcdefghijklmnopqrstuvwxyz0123456789';
          return alphabet[rand.nextInt(alphabet.length)];
        }).join();
        _ndCkCookie =
            'nd_ck=${_toBase36(DateTime.now().millisecondsSinceEpoch)}$suffix';
        await Future<void>.delayed(const Duration(milliseconds: 500));
        continue;
      }
      if (body != null && body.contains('Checking your browser')) {
        await Future<void>.delayed(const Duration(seconds: 1));
        continue;
      }
      if (body != null && body.isNotEmpty) return body;
      await Future<void>.delayed(const Duration(milliseconds: 800));
    }
    return last;
  }

  // ---------- Détail d'une histoire (description + tags + genres + nb épisodes) ----------
  static Future<StoryDetail> fetchStoryDetail(String url) async {
    final resolved = withDefaultLang(await resolveUrl(withDefaultLang(url)));
    StoryDetail? base;
    final html = await httpGetHtml(resolved);
    if (html != null) base = parseStoryDetailHtml(html, resolved);
    if (base == null) {
      try {
        base = !kIsWeb && Platform.isLinux
            ? await _fetchStoryDetailWithNode(resolved)
            : await _fetchStoryDetailWithWebView(resolved);
      } catch (e) {
        rethrow;
      }
    }
    return _enrichStoryDetail(base, resolved);
  }

  static StoryDetail? parseStoryDetailHtml(String html, String url) {
    if (html.length < 50000 || !html.contains('movie-sub')) return null;
    final titleRaw =
        RegExp(r'<h1[^>]*class="[^"]*movie-title[^"]*"[^>]*>([\s\S]*?)</h1>')
            .firstMatch(html)
            ?.group(1) ??
        RegExp(r'<h1[^>]*>([\s\S]*?)</h1>').firstMatch(html)?.group(1) ??
        '';
    final title = _decodeEntities(
      titleRaw.replaceAll(RegExp(r'<[^>]+>'), '').trim(),
    );
    if (title.isEmpty) return null;
    final img =
        RegExp(r'<meta[^>]*property="og:image"[^>]*content="([^"]+)"')
            .firstMatch(html)
            ?.group(1) ??
        RegExp(r'<meta[^>]*content="([^"]+)"[^>]*property="og:image"')
            .firstMatch(html)
            ?.group(1) ??
        '';
    final descRaw = RegExp(
      r'<div[^>]*class="[^"]*movie-desc[^"]*"[^>]*>([\s\S]*?)</div>',
    ).firstMatch(html)?.group(1);
    final desc = descRaw != null
        ? _decodeEntities(
            descRaw
                .replaceAll(RegExp(r'<[^>]+>'), ' ')
                .replaceAll(RegExp(r'\s+'), ' ')
                .trim(),
          )
        : null;
    final tags = <String>[];
    for (final m in RegExp(
      r'class="[^"]*movie-tag-pill[^"]*"[^>]*>([^<]*)<',
    ).allMatches(html)) {
      final t = _decodeEntities(m.group(1)!.replaceFirst('#', '').trim());
      if (t.isNotEmpty && !tags.contains(t)) tags.add(t);
    }
    int? count = int.tryParse(
      RegExp(r'Total DB:\s*(\d+)').firstMatch(html)?.group(1) ?? '',
    );
    if (count == null) {
      final sub =
          RegExp(r'class="[^"]*movie-sub[^"]*"[^>]*>([\s\S]*?)</p>')
              .firstMatch(html)
              ?.group(1) ??
          html;
      count = int.tryParse(
        RegExp(r'(\d+)\s*Épisodes').firstMatch(sub)?.group(1) ?? '',
      );
    }
    return StoryDetail(
      story: Story(
        title: title,
        imageUrl: _decodeEntities(img),
        url: url,
        description: (desc != null && desc.isNotEmpty) ? desc : null,
        tags: tags,
        episodeCount: count,
      ),
      tags: const [],
      genres: GenreMapper.slugs.keys.toList(),
      providers: const [],
    );
  }

  static Future<StoryDetail> _enrichStoryDetail(
    StoryDetail base,
    String resolvedUrl,
  ) async {
    final slugMatch =
        RegExp(r'/detail/watch/([^/?]+)').firstMatch(resolvedUrl) ??
        RegExp(r'/detail/watch/([^/?]+)').firstMatch(base.story.url);
    final slug = slugMatch?.group(1);
    if (slug == null) return base;

    final query = Uri.encodeComponent(
      base.story.title.isNotEmpty
          ? base.story.title
          : slug.replaceAll('-', ' '),
    );
    final results = await Future.wait([
      httpGet(
        'https://nartodrama.com/e/rs/detail/watch/${Uri.encodeComponent(slug)}/check-new-episodes?lang=fr-FR',
      ),
      httpGet(
        'https://nartodrama.com/search?q=$query&limit=10&lang=fr-FR',
        ajax: true,
      ),
    ]);

    int? count = base.story.episodeCount;
    final countBody = results[0];
    if (count == null && countBody != null) {
      try {
        final d = jsonDecode(countBody) as Map<String, dynamic>;
        final c =
            (d['current_count'] as num?) ??
            (d['api_count'] as num?) ??
            (d['new_count'] as num?);
        if (c != null && c.toInt() > 0) count = c.toInt();
      } catch (_) {}
    }

    final tagMap = <String, String>{};
    for (final t in base.story.tags) {
      final clean = t.replaceFirst('#', '').trim();
      if (clean.isNotEmpty) {
        tagMap.putIfAbsent(clean.toLowerCase(), () => clean);
      }
    }
    String? extraDesc;
    final searchBody = results[1];
    if (searchBody != null) {
      try {
        final d = jsonDecode(searchBody) as Map<String, dynamic>;
        final items = (d['items'] as List?) ?? const [];
        for (final item in items) {
          final m = item as Map<String, dynamic>;
          final u = m['url'] as String? ?? '';
          final um = RegExp(r'/detail/watch/([^/?]+)').firstMatch(u);
          if (um == null || um.group(1) != slug) continue;
          for (final t in (m['tags'] as List?) ?? const []) {
            final clean = '$t'.replaceFirst('#', '').trim();
            if (clean.isNotEmpty) {
              tagMap.putIfAbsent(clean.toLowerCase(), () => clean);
            }
          }
          final desc = (m['description'] as String?)?.trim();
          if (desc != null && desc.isNotEmpty) extraDesc = desc;
        }
      } catch (_) {}
    }

    final tags = tagMap.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    // Genres explicites issus de l'index `/genre/` + genres déduits des tags.
    await indexLocalGenres();
    final genreSet = <String>{
      ...GenreMapper.inferFromTags(tags),
      ...?_indexedGenresBySlug[slug],
    };
    final genres = genreSet.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return StoryDetail(
      story: base.story.copyWith(
        tags: tags,
        episodeCount: count,
        description:
            (base.story.description != null &&
                base.story.description!.isNotEmpty)
            ? base.story.description
            : extraDesc,
      ),
      tags: base.tags,
      genres: base.genres,
      providers: base.providers,
      provider: base.provider,
      storyGenres: genres,
    );
  }

  static DateTime? _lastGenreIndexAt;
  static Future<int>? _genreIndexRunning;
  static final Map<String, Set<String>> _indexedGenresBySlug = {};

  /// Indexe la page 1 de chaque genre canonique (`/genre/<slug>`) en HTTP simple :
  /// associe les genres publiés du site aux histoires déjà présentes en base.
  static Future<int> indexLocalGenres({bool force = false}) async {
    if (_genreIndexRunning != null) return _genreIndexRunning!;
    final last = _lastGenreIndexAt;
    if (!force &&
        last != null &&
        DateTime.now().difference(last) < const Duration(hours: 6)) {
      return 0;
    }
    final run = _runGenreIndex().whenComplete(() => _genreIndexRunning = null);
    _genreIndexRunning = run;
    return run;
  }

  static Future<int> _runGenreIndex() async {
    final bySlug = <String, Set<String>>{};
    final labelByGenreSlug = {
      for (final e in GenreMapper.slugs.entries) e.value: e.key,
    };

    void handlePage(String body) {
      if (!body.contains('data-watch-url')) return;
      final artRe = RegExp(
        r'<article\b[^>]*data-watch-url="([^"]+)"[^>]*>([\s\S]*?)</article>',
      );
      for (final m in artRe.allMatches(body)) {
        final wm = RegExp(r'/detail/watch/([^/?]+)').firstMatch(m.group(1)!);
        if (wm == null) continue;
        final slug = wm.group(1)!;
        final inner = m.group(2)!;
        final set = bySlug.putIfAbsent(slug, () => <String>{});
        for (final gm in RegExp(
          r'href="[^"]*/genre/([a-z0-9\-]+)[^"]*"',
        ).allMatches(inner)) {
          final label = labelByGenreSlug[gm.group(1)];
          if (label != null) set.add(label);
        }
      }
    }

    // Page 1 uniquement (25 histoires par genre) : léger et évite le rate-limit 429.
    final entries = GenreMapper.slugs.entries.toList();
    for (var i = 0; i < entries.length; i += 4) {
      final batch = entries.sublist(i, (i + 4).clamp(0, entries.length));
      await Future.wait(
        batch.map((e) async {
          final html = await httpGetHtml(
            'https://nartodrama.com/genre/${e.value}?lang=fr-FR&page=1',
          );
          if (html != null) handlePage(html);
        }),
      );
    }
    _indexedGenresBySlug.addAll(bySlug);
    _lastGenreIndexAt = DateTime.now();

    // Lie uniquement les histoires déjà présentes en base (pas d'insertion massive).
    final db = DatabaseService.instance;
    final existingUrls = await db.getStoryUrlsBySlug();
    var linked = 0;
    for (final e in existingUrls.entries) {
      final genres = _indexedGenresBySlug[e.key]?.toList();
      if (genres == null || genres.isEmpty) continue;
      genres.sort();
      await db.linkStoryTaxonomy(
        e.value,
        genres: genres,
        tags: null,
        replace: false,
      );
      linked++;
    }
    return linked;
  }

  // ---------- Import du catalogue local complet (/genre/<slug>?page=N) ----------
  static Future<int>? _localCatalogRunning;

  /// Parse les cartes `<article data-watch-url=".../detail/watch/<slug>" ...>` d'une page.
  static List<CatalogCard> parseCatalogCards(String html) {
    final labelByGenreSlug = {
      for (final e in GenreMapper.slugs.entries) e.value: e.key,
    };
    final artRe = RegExp(
      r'<article\b([^>]*data-watch-url="([^"]+)"[^>]*)>([\s\S]*?)</article>',
    );
    final out = <CatalogCard>[];
    for (final m in artRe.allMatches(html)) {
      final attrs = m.group(1)!;
      final rawUrl = _decodeEntities(m.group(2)!);
      final inner = m.group(3)!;
      final wm = RegExp(r'/detail/watch/([^/?]+)').firstMatch(rawUrl);
      if (wm == null) continue; // ignore les cartes /search/import fournisseur
      final slug = wm.group(1)!;
      final watchUrl = 'https://nartodrama.com/detail/watch/$slug?lang=fr-FR';

      final titleAttr = RegExp(r'data-movie-title="([^"]*)"')
          .firstMatch(attrs)
          ?.group(1);
      final h3 = RegExp(r'<h3[^>]*>([\s\S]*?)</h3>')
          .firstMatch(inner)
          ?.group(1);
      final rawTitle =
          titleAttr ??
          (h3 != null
              ? h3.replaceAll(RegExp(r'<[^>]+>'), '')
              : slug.replaceAll('-', ' '));
      final title = _decodeEntities(rawTitle.trim());
      if (title.isEmpty) continue;

      final imgMatch =
          RegExp(r'<img[^>]*\bsrc="([^"]+)"').firstMatch(inner)?.group(1) ?? '';
      var imageUrl = _decodeEntities(imgMatch);
      if (imageUrl.startsWith('/')) {
        imageUrl = 'https://nartodrama.com$imageUrl';
      }

      final epStr = RegExp(
        r'episode-badge[^>]*>\s*(?:Ép|Ep)\s*(\d+)',
        caseSensitive: false,
      ).firstMatch(inner)?.group(1);
      final epCount = int.tryParse(epStr ?? '');

      final genreSet = <String>{};
      for (final gm in RegExp(
        r'href="[^"]*/genre/([a-z0-9\-]+)[^"]*"',
      ).allMatches(inner)) {
        final label = labelByGenreSlug[gm.group(1)];
        if (label != null) genreSet.add(label);
      }
      final tagSet = <String>{};
      for (final tm in RegExp(
        r'class="([^"]*\bmovie-tag\b[^"]*)"[^>]*>([^<]*)<',
      ).allMatches(inner)) {
        if (tm.group(1)!.contains('movie-genre')) continue;
        final t = _decodeEntities(tm.group(2)!.replaceFirst('#', '').trim());
        if (t.isNotEmpty) tagSet.add(t);
      }

      final genres = genreSet.toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      final tags = tagSet.toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      _indexedGenresBySlug.putIfAbsent(slug, () => <String>{}).addAll(genres);
      out.add(
        CatalogCard(
          story: Story(
            title: title,
            imageUrl: imageUrl,
            url: watchUrl,
            episodeCount: epCount,
            tags: tags,
          ),
          genres: genres,
          tags: tags,
        ),
      );
    }
    return out;
  }

  /// Récupère [pagesPerGenre] pages par genre local (genres de GenreMapper.slugs, hors Adult) et les insère en base
  /// par lots au fil de l'eau. Retourne le nombre d'histoires distinctes importées.
  static Future<int> fetchLocalCatalog({
    int pagesPerGenre = 10,
    void Function(int totalImported, int genresDone, int totalGenres)?
    onProgress,
  }) {
    if (_localCatalogRunning != null) return _localCatalogRunning!;
    final run = _runLocalCatalog(
      pagesPerGenre: pagesPerGenre,
      onProgress: onProgress,
    ).whenComplete(() => _localCatalogRunning = null);
    _localCatalogRunning = run;
    return run;
  }

  static Future<int> _runLocalCatalog({
    required int pagesPerGenre,
    void Function(int totalImported, int genresDone, int totalGenres)?
    onProgress,
  }) async {
    final db = DatabaseService.instance;
    await db.saveTaxonomy('genre', GenreMapper.slugs.keys);
    final allImported = <String>{};
    final entries = GenreMapper.slugs.entries.toList();

    for (var gi = 0; gi < entries.length; gi++) {
      final entry = entries[gi];
      final pages = List<int>.generate(pagesPerGenre, (i) => i + 1);
      final genreCards = <String, CatalogCard>{};
      var failedPages = 0;

      for (var i = 0; i < pages.length; i += 4) {
        final batch = pages.sublist(i, (i + 4).clamp(0, pages.length));
        final results = await Future.wait(
          batch.map(
            (p) => httpGetHtml(
              'https://nartodrama.com/genre/${entry.value}?lang=fr-FR&page=$p',
            ),
          ),
        );
        for (final html in results) {
          if (html == null || !html.contains('data-watch-url')) {
            failedPages++;
            continue;
          }
          for (final c in parseCatalogCards(html)) {
            genreCards[c.story.url] = genreCards[c.story.url]?.merge(c) ?? c;
          }
        }
        // Si un batch complet échoue (réseau coupé / blocage), on passe au genre suivant.
        if (results.every((r) => r == null)) break;
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }

      if (genreCards.isNotEmpty) {
        await db.upsertCatalogCards(genreCards.values.toList());
        allImported.addAll(genreCards.keys);
      }
      onProgress?.call(allImported.length, gi + 1, entries.length);
      if (failedPages == pagesPerGenre) {
        // Toutes les pages du genre ont échoué : petit délai avant de continuer.
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
    return allImported.length;
  }

  static String _decodeEntities(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#039;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  static Future<StoryDetail> _fetchStoryDetailWithNode(String url) async {
    final tmp = Directory.systemTemp.createTempSync('showdrama_detail_');
    final scriptPath = '${tmp.path}/detail.js';
    final script = r'''
const fs = require('fs');
const PLAYWRIGHT_CANDIDATES = [
  process.env.PLAYWRIGHT_PATH,
  '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright',
  '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules/playwright',
];
let pw = null;
for (const c of PLAYWRIGHT_CANDIDATES) { if (!c) continue; try { pw = require(c); break; } catch(e) {} }
if (!pw) { try { pw = require('playwright'); } catch(e) {} }
if (!pw) { console.error('playwright not found'); process.exit(1); }
const { chromium: chr } = pw;
const exeCandidates = [
  process.env.CHROME_PATH,
  '/home/koromerzhin/.cache/ms-playwright/chromium-1254/chrome-linux64/chrome',
  '/home/koromerzhin/.cache/ms-playwright/chromium-1248/chrome-linux64/chrome',
  '/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser',
];
let exe = null;
for (const c of exeCandidates) { if (c && fs.existsSync(c)) { exe = c; break; } }
const origin = 'https://nartodrama.com';
const inputUrl = process.argv[2];
(async () => {
  const browser = await chr.launch({ headless: true, ...(exe ? { executablePath: exe } : {}) });
  const context = await browser.newContext({ userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36', locale: 'fr-FR' });
  const page = await context.newPage();
  for (let __a=0; __a<3; __a++) { try { await page.goto(inputUrl, { waitUntil: 'domcontentloaded', timeout: 90000 }); break; } catch (__e) { if (__a===2) throw __e; await page.waitForTimeout(2000); } }
  await page.waitForTimeout(5000);
  const finalUrl = page.url();
  const html = await page.content();
  let title = null, description = null, image = null;
  const ldRegex = /<script[^>]*type="application\/ld\+json"[^>]*>(.*?)<\/script>/gs;
  let m;
  while ((m = ldRegex.exec(html)) !== null) {
    try {
      const d = JSON.parse(m[1]);
      if (d && d['@type']==='TVSeries') {
        title = (d.name || title || '').replace(' - Streaming gratuit', '').trim();
        description = d.description || description;
        image = d.image || image;
      }
    } catch(e){}
  }
  const md = html.match(/class="movie-desc"[^>]*>([\s\S]*?)<\/div>/);
  if (md && md[1].trim()) description = md[1].replace(/<[^>]+>/g,'').trim();
  const tags = [];
  const tagRe = /class="movie-tag-pill"[^>]*>([^<]*)/g;
  let tm;
  while ((tm = tagRe.exec(html)) !== null) {
    const t = tm[1].replace(/^#/, '').trim();
    if (t && !tags.includes(t)) tags.push(t);
  }
  if (!title) {
    const t = html.match(/<title>([^<]*)<\/title>/);
    if (t) title = t[1].replace(' - Streaming gratuit','').trim();
  }
  if (image && image.startsWith('/')) image = origin + image;
  if (!image) image = '';
  const ecMatch = html.match(/(\d+)\s*[ée]pisodes/i) || html.match(/Playable:\s*(\d+)/i);
  const slugM = (finalUrl || inputUrl).match(/\/detail\/watch\/([^/]+)/);
  let apiCount = null;
  if (slugM) {
    const countUrl = origin + '/e/rs/detail/watch/' + encodeURIComponent(decodeURIComponent(slugM[1])) + '/check-new-episodes?lang=fr-FR';
    try { apiCount = await page.evaluate(async (u) => { const r = await fetch(u, { credentials: 'include' }); const d = await r.json(); return d.current_count || d.new_count || d.api_count || null; }, countUrl); } catch(e){}
  }
  const episodeCount = apiCount ? parseInt(apiCount, 10) : (ecMatch ? parseInt(ecMatch[1], 10) : null);
  function labels(re) {
    const out = []; let x;
    while ((x = re.exec(html)) !== null) {
      const t = x[1].replace(/^#/,'').trim();
      if (t && !out.includes(t)) out.push(t);
    }
    return out;
  }
  const genres = labels(/href="[^"]*\/genre\/[^"]*"[^>]*>([^<]+)</g);
  const allTags = labels(/href="[^"]*\/tag\/[^"]*"[^>]*>([^<]+)</g);
  const providers = labels(/class="nd-pv-opt-name"[^>]*>([^<]+)</g);
  const pvBtn = html.match(/class="nd-pv-btn"[^>]*data-pv="([^"]+)"/);
  const provider = pvBtn ? pvBtn[1] : '';
  console.log(JSON.stringify({ title: title || '', image, url: finalUrl || inputUrl, description: description || '', tags, episodeCount, genres, allTags, providers, provider }));
  await browser.close();
})();
''';
    await File(scriptPath).writeAsString(script);
    final node = await _findNode();
    final result = await Process.run(
      node,
      [scriptPath, url],
      environment: {
        'NODE_PATH': [
          '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules',
          '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules',
        ].join(':'),
      },
    );
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
    if (result.exitCode != 0) {
      throw Exception('Détail échoué: ${result.stderr}');
    }
    final decoded = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    return StoryDetail(
      story: Story(
        title: decoded['title'] as String,
        imageUrl: decoded['image'] as String,
        url: decoded['url'] as String,
        description: (decoded['description'] as String?)?.isEmpty == true
            ? null
            : decoded['description'] as String?,
        tags: (decoded['tags'] as List?)?.cast<String>() ?? const [],
        episodeCount: (decoded['episodeCount'] as num?)?.toInt(),
      ),
      tags: (decoded['allTags'] as List?)?.cast<String>() ?? const [],
      genres: (decoded['genres'] as List?)?.cast<String>() ?? const [],
      providers: (decoded['providers'] as List?)?.cast<String>() ?? const [],
      provider: decoded['provider'] as String?,
    );
  }

  static Future<StoryDetail> _fetchStoryDetailWithWebView(String url) async {
    final completer = Completer<StoryDetail>();
    HeadlessInAppWebView? headless;
    headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(url)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
      ),
      onLoadStop: (controller, u) async {
        if (completer.isCompleted) return;
        await Future.delayed(const Duration(seconds: 5));
        if (completer.isCompleted) return;
        final js = r'''
(function() {
  function abs(u){ if(!u) return ''; if(u.startsWith('http')) return u; if(u.startsWith('/')) return 'https://nartodrama.com'+u; return u; }
  let title=null, description=null, image=null;
  document.querySelectorAll('script[type="application/ld+json"]').forEach(s=>{
    try {
      const d=JSON.parse(s.textContent);
      if(d && d['@type']==='TVSeries'){
        title=(d.name||title||'').replace(' - Streaming gratuit','').trim();
        description=d.description||description;
        image=d.image||image;
      }
    } catch(e){}
  });
  const md=document.querySelector('.movie-desc');
  if(md && md.textContent.trim()) description=md.textContent.trim();
  const tags=Array.from(document.querySelectorAll('.movie-tag-pill')).map(e=>e.textContent.replace(/^#/,'').trim()).filter(Boolean);
  if(!title){ const t=document.querySelector('title'); if(t) title=t.textContent.replace(' - Streaming gratuit','').trim(); }
  if(image && image.startsWith('/')) image=abs(image);
  const ecMatch = document.documentElement.outerHTML.match(/(\d+)\s*[ée]pisodes/i) || document.documentElement.outerHTML.match(/Playable:\s*(\d+)/i);
  const episodeCount = ecMatch ? parseInt(ecMatch[1], 10) : null;
  const html = document.documentElement.outerHTML;
  function labels(re){ const out=[]; let x; while((x=re.exec(html))!==null){ const t=x[1].replace(/^#/,'').trim(); if(t && !out.includes(t)) out.push(t); } return out; }
  const genres = labels(/href="[^"]*\/genre\/[^"]*"[^>]*>([^<]+)</g);
  const allTags = labels(/href="[^"]*\/tag\/[^"]*"[^>]*>([^<]+)</g);
  const providers = labels(/class="nd-pv-opt-name"[^>]*>([^<]+)</g);
  const pvBtn = html.match(/class="nd-pv-btn"[^>]*data-pv="([^"]+)"/);
  return JSON.stringify({title:title||'', image:image||'', url: location.href, description:description||'', tags:tags, episodeCount:episodeCount, genres:genres, allTags:allTags, providers:providers, provider: pvBtn ? pvBtn[1] : ''});
})();
''';
        try {
          final raw = await controller.evaluateJavascript(source: js);
          final decoded = raw is String ? jsonDecode(raw) : raw;
          final m = decoded as Map<String, dynamic>;
          completer.complete(
            StoryDetail(
              story: Story(
                title: m['title'] as String,
                imageUrl: m['image'] as String,
                url: m['url'] as String,
                description: (m['description'] as String?)?.isEmpty == true
                    ? null
                    : m['description'] as String?,
                tags: (m['tags'] as List?)?.cast<String>() ?? const [],
                episodeCount: (m['episodeCount'] as num?)?.toInt(),
              ),
              tags: (m['allTags'] as List?)?.cast<String>() ?? const [],
              genres: (m['genres'] as List?)?.cast<String>() ?? const [],
              providers: (m['providers'] as List?)?.cast<String>() ?? const [],
              provider: m['provider'] as String?,
            ),
          );
        } catch (e) {
          completer.completeError(e);
        }
      },
      onReceivedError: (controller, request, error) =>
          _failMainFrameError(completer, request, error),
    );
    await headless.run();
    try {
      return await completer.future.timeout(const Duration(minutes: 2));
    } finally {
      await headless.dispose();
    }
  }

  // ---------- Recherche texte ----------
  static Future<List<Story>> searchStories(String query) async {
    if (query.trim().isEmpty) return [];
    if (!kIsWeb && Platform.isLinux) return _searchStoriesWithNode(query);
    return _searchStoriesWithWebView(query);
  }

  static Future<List<Story>> _searchStoriesWithNode(String query) async {
    final tmp = Directory.systemTemp.createTempSync('showdrama_search_');
    final scriptPath = '${tmp.path}/search.js';
    final script = r'''
const fs = require('fs');
const PLAYWRIGHT_CANDIDATES = [
  process.env.PLAYWRIGHT_PATH,
  '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright',
  '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules/playwright',
];
let pw = null;
for (const c of PLAYWRIGHT_CANDIDATES) { if (!c) continue; try { pw = require(c); break; } catch(e) {} }
if (!pw) { try { pw = require('playwright'); } catch(e) {} }
if (!pw) { console.error('playwright not found'); process.exit(1); }
const { chromium: chr } = pw;
const exeCandidates = [
  process.env.CHROME_PATH,
  '/home/koromerzhin/.cache/ms-playwright/chromium-1254/chrome-linux64/chrome',
  '/home/koromerzhin/.cache/ms-playwright/chromium-1248/chrome-linux64/chrome',
  '/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser',
];
let exe = null;
for (const c of exeCandidates) { if (c && fs.existsSync(c)) { exe = c; break; } }
const origin = 'https://nartodrama.com';
const query = process.argv[2];
function abs(u) { if (!u) return ''; if (u.startsWith('http')) return u; if (u.startsWith('/')) return origin + u; return u; }
(async () => {
  const browser = await chr.launch({ headless: true, ...(exe ? { executablePath: exe } : {}) });
  const context = await browser.newContext({ userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36', locale: 'fr-FR' });
  const page = await context.newPage();
  for (let __a=0; __a<3; __a++) { try { await page.goto(origin + '/?lang=fr-FR', { waitUntil: 'domcontentloaded', timeout: 90000 }); break; } catch (__e) { if (__a===2) throw __e; await page.waitForTimeout(2000); } }
  await page.waitForTimeout(6000);
  const searchUrl = origin + '/search?q=' + encodeURIComponent(query) + '&limit=50&lang=fr-FR';
  const data = await page.evaluate(async (u) => {
    const r = await fetch(u, { headers: { 'X-Requested-With': 'XMLHttpRequest' }, credentials: 'include' });
    return r.json();
  }, searchUrl);
  const items = (data && Array.isArray(data.items)) ? data.items : [];
  const out = items.map(e => ({
    title: e.title || '',
    image: abs(e.poster_url || ''),
    url: abs(e.url || ''),
    description: e.description || '',
    tags: Array.isArray(e.tags) ? e.tags : [],
  }));
  console.log(JSON.stringify(out));
  await browser.close();
})();
''';
    await File(scriptPath).writeAsString(script);
    final node = await _findNode();
    final result = await Process.run(
      node,
      [scriptPath, query],
      environment: {
        'NODE_PATH': [
          '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules',
          '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules',
        ].join(':'),
      },
    );
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
    if (result.exitCode != 0) {
      throw Exception('Recherche échouée: ${result.stderr}');
    }
    final decoded = jsonDecode(result.stdout as String) as List;
    return decoded
        .map(
          (e) => Story(
            title: e['title'] as String,
            imageUrl: e['image'] as String,
            url: e['url'] as String,
            description: (e['description'] as String?)?.isEmpty == true
                ? null
                : e['description'] as String?,
            tags: (e['tags'] as List?)?.cast<String>() ?? const [],
          ),
        )
        .toList();
  }

  static Future<List<Story>> _searchStoriesWithWebView(String query) async {
    const origin = 'https://nartodrama.com';
    final data = await _fetchJsonWithWebView(
      '$origin/search?q=${Uri.encodeComponent(query)}&limit=50&lang=fr-FR',
    );
    final items = (data is Map && data['items'] is List)
        ? data['items'] as List
        : const [];
    return items.map((e) {
      final u = (e['url'] as String?) ?? '';
      return Story(
        title: (e['title'] as String?) ?? '',
        imageUrl: (e['poster_url'] as String?) ?? '',
        url: u.startsWith('http') ? u : '$origin$u',
        description: (e['description'] as String?)?.isEmpty == true
            ? null
            : e['description'] as String?,
        tags: (e['tags'] as List?)?.cast<String>() ?? const [],
      );
    }).toList();
  }

  // ---------- Tags ----------
  static Future<List<Map<String, String>>> fetchTags() async {
    if (!kIsWeb && Platform.isLinux) return _fetchTagsWithNode();
    return _fetchTagsWithWebView();
  }

  static Future<List<Map<String, String>>> _fetchTagsWithNode() async {
    final tmp = Directory.systemTemp.createTempSync('showdrama_tags_');
    final scriptPath = '${tmp.path}/tags.js';
    final script = r'''
const fs = require('fs');
const PLAYWRIGHT_CANDIDATES = [
  process.env.PLAYWRIGHT_PATH,
  '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright',
  '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules/playwright',
];
let pw = null;
for (const c of PLAYWRIGHT_CANDIDATES) { if (!c) continue; try { pw = require(c); break; } catch(e) {} }
if (!pw) { try { pw = require('playwright'); } catch(e) {} }
if (!pw) { console.error('playwright not found'); process.exit(1); }
const { chromium: chr } = pw;
const exeCandidates = [
  process.env.CHROME_PATH,
  '/home/koromerzhin/.cache/ms-playwright/chromium-1254/chrome-linux64/chrome',
  '/home/koromerzhin/.cache/ms-playwright/chromium-1248/chrome-linux64/chrome',
  '/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser',
];
let exe = null;
for (const c of exeCandidates) { if (c && fs.existsSync(c)) { exe = c; break; } }
const origin = 'https://nartodrama.com';
(async () => {
  const browser = await chr.launch({ headless: true, ...(exe ? { executablePath: exe } : {}) });
  const context = await browser.newContext({ userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36', locale: 'fr-FR' });
  const page = await context.newPage();
  for (let __a=0; __a<3; __a++) { try { await page.goto(origin + '/tags?lang=fr-FR', { waitUntil: 'domcontentloaded', timeout: 90000 }); break; } catch (__e) { if (__a===2) throw __e; await page.waitForTimeout(2000); } }
  await page.waitForTimeout(6000);
  const out = await page.evaluate(() => {
    const seen = new Set();
    const arr = [];
    document.querySelectorAll('a[href*="/tag/"]').forEach(a => {
      const m = a.href.match(/\/tag\/([^?]+)/);
      if (!m) return;
      const slug = decodeURIComponent(m[1]);
      if (seen.has(slug)) return;
      seen.add(slug);
      arr.push({ slug, label: a.textContent.trim() });
    });
    return arr;
  });
  console.log(JSON.stringify(out));
  await browser.close();
})();
''';
    await File(scriptPath).writeAsString(script);
    final node = await _findNode();
    final result = await Process.run(
      node,
      [scriptPath],
      environment: {
        'NODE_PATH': [
          '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules',
          '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules',
        ].join(':'),
      },
    );
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
    if (result.exitCode != 0) throw Exception('Tags échoué: ${result.stderr}');
    final decoded = jsonDecode(result.stdout as String) as List;
    return decoded
        .map(
          (e) => {'slug': e['slug'] as String, 'label': e['label'] as String},
        )
        .toList();
  }

  static Future<List<Map<String, String>>> _fetchTagsWithWebView() async {
    final completer = Completer<List<Map<String, String>>>();
    HeadlessInAppWebView? headless;
    headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(
        url: WebUri('https://nartodrama.com/tags?lang=fr-FR'),
      ),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
      ),
      onLoadStop: (controller, url) async {
        if (completer.isCompleted) return;
        await Future.delayed(const Duration(seconds: 6));
        if (completer.isCompleted) return;
        final js = r'''
        (function() {
          const seen = new Set();
          const arr = [];
          document.querySelectorAll('a[href*="/tag/"]').forEach(a => {
            const m = a.href.match(/\/tag\/([^?]+)/);
            if (!m) return;
            const slug = decodeURIComponent(m[1]);
            if (seen.has(slug)) return;
            seen.add(slug);
            arr.push({ slug: slug, label: a.textContent.trim() });
          });
          return JSON.stringify(arr);
        })();
        ''';
        try {
          final raw = await controller.evaluateJavascript(source: js);
          final decoded = raw is String ? jsonDecode(raw) : raw;
          final list = (decoded as List)
              .map(
                (e) => {
                  'slug': e['slug'] as String,
                  'label': e['label'] as String,
                },
              )
              .toList();
          completer.complete(list);
        } catch (e) {
          completer.completeError(e);
        }
      },
      onReceivedError: (controller, request, error) =>
          _failMainFrameError(completer, request, error),
    );
    await headless.run();
    try {
      return await completer.future.timeout(const Duration(minutes: 2));
    } finally {
      await headless.dispose();
    }
  }

  // ---------- Genres ----------
  static Future<List<Map<String, String>>> fetchGenres() async {
    if (!kIsWeb && Platform.isLinux) return _fetchGenresWithNode();
    return _fetchGenresWithWebView();
  }

  static Future<List<Map<String, String>>> _fetchGenresWithNode() async {
    final tmp = Directory.systemTemp.createTempSync('showdrama_genres_');
    final scriptPath = '${tmp.path}/genres.js';
    final script = r'''
const fs = require('fs');
const PLAYWRIGHT_CANDIDATES = [
  process.env.PLAYWRIGHT_PATH,
  '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright',
  '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules/playwright',
];
let pw = null;
for (const c of PLAYWRIGHT_CANDIDATES) { if (!c) continue; try { pw = require(c); break; } catch(e) {} }
if (!pw) { try { pw = require('playwright'); } catch(e) {} }
if (!pw) { console.error('playwright not found'); process.exit(1); }
const { chromium: chr } = pw;
const exeCandidates = [
  process.env.CHROME_PATH,
  '/home/koromerzhin/.cache/ms-playwright/chromium-1254/chrome-linux64/chrome',
  '/home/koromerzhin/.cache/ms-playwright/chromium-1248/chrome-linux64/chrome',
  '/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser',
];
let exe = null;
for (const c of exeCandidates) { if (c && fs.existsSync(c)) { exe = c; break; } }
const origin = 'https://nartodrama.com';
(async () => {
  const browser = await chr.launch({ headless: true, ...(exe ? { executablePath: exe } : {}) });
  const context = await browser.newContext({ userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36', locale: 'fr-FR' });
  const page = await context.newPage();
  for (let __a=0; __a<3; __a++) { try { await page.goto(origin + '/genres?lang=fr-FR', { waitUntil: 'domcontentloaded', timeout: 90000 }); break; } catch (__e) { if (__a===2) throw __e; await page.waitForTimeout(2000); } }
  await page.waitForTimeout(6000);
  const out = await page.evaluate(() => {
    const seen = new Set();
    const arr = [];
    document.querySelectorAll('a[href*="/genre/"]').forEach(a => {
      const m = a.href.match(/\/genre\/([^?]+)/);
      if (!m) return;
      const slug = decodeURIComponent(m[1]);
      if (seen.has(slug)) return;
      seen.add(slug);
      arr.push({ slug, label: a.textContent.trim() });
    });
    return arr;
  });
  console.log(JSON.stringify(out));
  await browser.close();
})();
''';
    await File(scriptPath).writeAsString(script);
    final node = await _findNode();
    final result = await Process.run(
      node,
      [scriptPath],
      environment: {
        'NODE_PATH': [
          '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules',
          '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules',
        ].join(':'),
      },
    );
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
    if (result.exitCode != 0) {
      throw Exception('Genres échoué: ${result.stderr}');
    }
    final decoded = jsonDecode(result.stdout as String) as List;
    return decoded
        .map(
          (e) => {'slug': e['slug'] as String, 'label': e['label'] as String},
        )
        .toList();
  }

  static Future<List<Map<String, String>>> _fetchGenresWithWebView() async {
    final completer = Completer<List<Map<String, String>>>();
    HeadlessInAppWebView? headless;
    headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(
        url: WebUri('https://nartodrama.com/genres?lang=fr-FR'),
      ),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
      ),
      onLoadStop: (controller, url) async {
        if (completer.isCompleted) return;
        await Future.delayed(const Duration(seconds: 6));
        if (completer.isCompleted) return;
        final js = r'''
        (function() {
          const seen = new Set();
          const arr = [];
          document.querySelectorAll('a[href*="/genre/"]').forEach(a => {
            const m = a.href.match(/\/genre\/([^?]+)/);
            if (!m) return;
            const slug = decodeURIComponent(m[1]);
            if (seen.has(slug)) return;
            seen.add(slug);
            arr.push({ slug: slug, label: a.textContent.trim() });
          });
          return JSON.stringify(arr);
        })();
        ''';
        try {
          final raw = await controller.evaluateJavascript(source: js);
          final decoded = raw is String ? jsonDecode(raw) : raw;
          final list = (decoded as List)
              .map(
                (e) => {
                  'slug': e['slug'] as String,
                  'label': e['label'] as String,
                },
              )
              .toList();
          completer.complete(list);
        } catch (e) {
          completer.completeError(e);
        }
      },
      onReceivedError: (controller, request, error) =>
          _failMainFrameError(completer, request, error),
    );
    await headless.run();
    try {
      return await completer.future.timeout(const Duration(minutes: 2));
    } finally {
      await headless.dispose();
    }
  }

  // ---------- Browse by tag / genre ----------
  static Future<List<Story>> fetchByTag(String slug, {int page = 1}) async {
    final url = 'https://nartodrama.com/tag/$slug?lang=fr-FR&page=$page';
    if (!kIsWeb && Platform.isLinux) return _fetchListingWithNode(url);
    return _fetchListingWithWebView(url);
  }

  static Future<List<Story>> fetchByGenre(String slug, {int page = 1}) async {
    final url = 'https://nartodrama.com/genre/$slug?lang=fr-FR&page=$page';
    if (!kIsWeb && Platform.isLinux) return _fetchListingWithNode(url);
    return _fetchListingWithWebView(url);
  }

  static Future<List<Story>> _fetchListingWithNode(String rawUrl) async {
    final url = withDefaultLang(rawUrl);
    final tmp = Directory.systemTemp.createTempSync('showdrama_listing_');
    final scriptPath = '${tmp.path}/listing.js';
    final script = r'''
const fs = require('fs');
const PLAYWRIGHT_CANDIDATES = [
  process.env.PLAYWRIGHT_PATH,
  '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright',
  '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules/playwright',
];
let pw = null;
for (const c of PLAYWRIGHT_CANDIDATES) { if (!c) continue; try { pw = require(c); break; } catch(e) {} }
if (!pw) { try { pw = require('playwright'); } catch(e) {} }
if (!pw) { console.error('playwright not found'); process.exit(1); }
const { chromium: chr } = pw;
const exeCandidates = [
  process.env.CHROME_PATH,
  '/home/koromerzhin/.cache/ms-playwright/chromium-1254/chrome-linux64/chrome',
  '/home/koromerzhin/.cache/ms-playwright/chromium-1248/chrome-linux64/chrome',
  '/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser',
];
let exe = null;
for (const c of exeCandidates) { if (c && fs.existsSync(c)) { exe = c; break; } }
const origin = 'https://nartodrama.com';
const inputUrl = process.argv[2];
function abs(u) { if (!u) return ''; if (u.startsWith('http')) return u; if (u.startsWith('/')) return origin + u; return u; }
(async () => {
  const browser = await chr.launch({ headless: true, ...(exe ? { executablePath: exe } : {}) });
  const context = await browser.newContext({ userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36', locale: 'fr-FR' });
  const page = await context.newPage();
  for (let __a=0; __a<3; __a++) { try { await page.goto(inputUrl, { waitUntil: 'domcontentloaded', timeout: 90000 }); break; } catch (__e) { if (__a===2) throw __e; await page.waitForTimeout(2000); } }
  await page.waitForTimeout(6000);
  const out = await page.evaluate(() => {
    const items = [];
    document.querySelectorAll('script[type="application/ld+json"]').forEach(s => {
      try {
        const d = JSON.parse(s.textContent);
        if (d && d['@type']==='CollectionPage' && d.mainEntity && d.mainEntity.itemListElement) {
          d.mainEntity.itemListElement.forEach(it => {
            items.push({ title: it.name || '', image: it.image || '', url: it.url || '' });
          });
        }
      } catch(e){}
    });
    return items;
  });
  const absd = out.map(e => ({ title: e.title, image: abs(e.image), url: abs(e.url) }));
  console.log(JSON.stringify(absd));
  await browser.close();
})();
''';
    await File(scriptPath).writeAsString(script);
    final node = await _findNode();
    final result = await Process.run(
      node,
      [scriptPath, url],
      environment: {
        'NODE_PATH': [
          '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules',
          '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules',
        ].join(':'),
      },
    );
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
    if (result.exitCode != 0) {
      throw Exception('Listing échoué: ${result.stderr}');
    }
    final decoded = jsonDecode(result.stdout as String) as List;
    return decoded
        .map(
          (e) => Story(
            title: e['title'] as String,
            imageUrl: e['image'] as String,
            url: e['url'] as String,
            description: null,
            tags: const [],
          ),
        )
        .toList();
  }

  static Future<List<Story>> _fetchListingWithWebView(String rawUrl) async {
    final url = withDefaultLang(rawUrl);
    final completer = Completer<List<Story>>();
    HeadlessInAppWebView? headless;
    headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(url)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
      ),
      onLoadStop: (controller, u) async {
        if (completer.isCompleted) return;
        await Future.delayed(const Duration(seconds: 6));
        if (completer.isCompleted) return;
        final js = r'''
        (function() {
          const origin = 'https://nartodrama.com';
          function abs(u){ if(!u) return ''; if(u.startsWith('http')) return u; if(u.startsWith('/')) return origin+u; return u; }
          const items = [];
          document.querySelectorAll('script[type="application/ld+json"]').forEach(s => {
            try {
              const d = JSON.parse(s.textContent);
              if (d && d['@type']==='CollectionPage' && d.mainEntity && d.mainEntity.itemListElement) {
                d.mainEntity.itemListElement.forEach(it => {
                  items.push({ title: it.name||'', image: abs(it.image||''), url: abs(it.url||'') });
                });
              }
            } catch(e){}
          });
          return JSON.stringify(items);
        })();
        ''';
        try {
          final raw = await controller.evaluateJavascript(source: js);
          final decoded = raw is String ? jsonDecode(raw) : raw;
          final list = (decoded as List)
              .map(
                (e) => Story(
                  title: e['title'] as String,
                  imageUrl: e['image'] as String,
                  url: e['url'] as String,
                ),
              )
              .toList();
          completer.complete(list);
        } catch (e) {
          completer.completeError(e);
        }
      },
      onReceivedError: (controller, request, error) =>
          _failMainFrameError(completer, request, error),
    );
    await headless.run();
    try {
      return await completer.future.timeout(const Duration(minutes: 2));
    } finally {
      await headless.dispose();
    }
  }

  // ---------- Providers ----------
  static Future<List<Map<String, String>>> fetchProviders() async {
    if (!kIsWeb && Platform.isLinux) return _fetchProvidersWithNode();
    return _fetchProvidersWithWebView();
  }

  static Future<List<Map<String, String>>> _fetchProvidersWithNode() async {
    final tmp = Directory.systemTemp.createTempSync('showdrama_providers_');
    final scriptPath = '${tmp.path}/providers.js';
    final script = r'''
const fs = require('fs');
const PLAYWRIGHT_CANDIDATES = [
  process.env.PLAYWRIGHT_PATH,
  '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright',
  '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules/playwright',
];
let pw = null;
for (const c of PLAYWRIGHT_CANDIDATES) { if (!c) continue; try { pw = require(c); break; } catch(e) {} }
if (!pw) { try { pw = require('playwright'); } catch(e) {} }
if (!pw) { console.error('playwright not found'); process.exit(1); }
const { chromium: chr } = pw;
const exeCandidates = [
  process.env.CHROME_PATH,
  '/home/koromerzhin/.cache/ms-playwright/chromium-1254/chrome-linux64/chrome',
  '/home/koromerzhin/.cache/ms-playwright/chromium-1248/chrome-linux64/chrome',
  '/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser',
];
let exe = null;
for (const c of exeCandidates) { if (c && fs.existsSync(c)) { exe = c; break; } }
const origin = 'https://nartodrama.com';
(async () => {
  const browser = await chr.launch({ headless: true, ...(exe ? { executablePath: exe } : {}) });
  const context = await browser.newContext({ userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36', locale: 'fr-FR' });
  const page = await context.newPage();
  for (let __a=0; __a<3; __a++) { try { await page.goto(origin + '/?lang=fr-FR', { waitUntil: 'domcontentloaded', timeout: 90000 }); break; } catch (__e) { if (__a===2) throw __e; await page.waitForTimeout(2000); } }
  await page.waitForTimeout(6000);
  const data = await page.evaluate(async () => {
    const r = await fetch('https://nartodrama.com/home/providers/sections?lang=fr-FR&tab-provider=anyreel', { headers: { 'X-Requested-With': 'XMLHttpRequest' }, credentials: 'include' });
    return r.json();
  });
  const providers = (data && Array.isArray(data.providers)) ? data.providers : [];
  console.log(JSON.stringify(providers.map(p => ({ key: p.key, label: p.label }))));
  await browser.close();
})();
''';
    await File(scriptPath).writeAsString(script);
    final node = await _findNode();
    final result = await Process.run(
      node,
      [scriptPath],
      environment: {
        'NODE_PATH': [
          '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules',
          '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules',
        ].join(':'),
      },
    );
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
    if (result.exitCode != 0) {
      throw Exception('Fournisseurs échoué: ${result.stderr}');
    }
    final decoded = jsonDecode(result.stdout as String) as List;
    return decoded
        .map((e) => {'key': e['key'] as String, 'label': e['label'] as String})
        .toList();
  }

  static Future<List<Map<String, String>>> _fetchProvidersWithWebView() async {
    final data = await _fetchJsonWithWebView(
      'https://nartodrama.com/home/providers/sections?lang=fr-FR&tab-provider=anyreel',
    );
    final providers = (data is Map && data['providers'] is List)
        ? data['providers'] as List
        : const [];
    return providers
        .map((e) => {'key': e['key'] as String, 'label': e['label'] as String})
        .toList();
  }

  static Future<List<({String key, String label, List<Story> items})>>
  fetchProviderSections(
    String provider, {
    String? onlyTab,
    int page = 1,
  }) async {
    if (!kIsWeb && Platform.isLinux) {
      return _fetchProviderSectionsWithNode(
        provider,
        onlyTab: onlyTab,
        page: page,
      );
    }
    return _fetchProviderSectionsWithWebView(
      provider,
      onlyTab: onlyTab,
      page: page,
    );
  }

  static Future<List<({String key, String label, List<Story> items})>>
  _fetchProviderSectionsWithNode(
    String provider, {
    String? onlyTab,
    int page = 1,
  }) async {
    final tmp = Directory.systemTemp.createTempSync('showdrama_psections_');
    final scriptPath = '${tmp.path}/psections.js';
    final script = r'''
const fs = require('fs');
const PLAYWRIGHT_CANDIDATES = [
  process.env.PLAYWRIGHT_PATH,
  '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright',
  '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules/playwright',
];
let pw = null;
for (const c of PLAYWRIGHT_CANDIDATES) { if (!c) continue; try { pw = require(c); break; } catch(e) {} }
if (!pw) { try { pw = require('playwright'); } catch(e) {} }
if (!pw) { console.error('playwright not found'); process.exit(1); }
const { chromium: chr } = pw;
const exeCandidates = [
  process.env.CHROME_PATH,
  '/home/koromerzhin/.cache/ms-playwright/chromium-1254/chrome-linux64/chrome',
  '/home/koromerzhin/.cache/ms-playwright/chromium-1248/chrome-linux64/chrome',
  '/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser',
];
let exe = null;
for (const c of exeCandidates) { if (c && fs.existsSync(c)) { exe = c; break; } }
const origin = 'https://nartodrama.com';
const provider = process.argv[2];
const onlyTab = process.argv[3] || '';
const pageNum = parseInt(process.argv[4] || '1', 10) || 1;
function abs(u) { if (!u) return ''; if (u.startsWith('http')) return u; if (u.startsWith('/')) return origin + u; return u; }
(async () => {
  const browser = await chr.launch({ headless: true, ...(exe ? { executablePath: exe } : {}) });
  const context = await browser.newContext({ userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36', locale: 'fr-FR' });
  const page = await context.newPage();
  for (let __a=0; __a<3; __a++) { try { await page.goto(origin + '/?lang=fr-FR', { waitUntil: 'domcontentloaded', timeout: 90000 }); break; } catch (__e) { if (__a===2) throw __e; await page.waitForTimeout(2000); } }
  await page.waitForTimeout(6000);
  const data = await page.evaluate(async ({ prov, onlyTab, pageNum }) => {
    let u = 'https://nartodrama.com/home/providers/sections?provider=' + encodeURIComponent(prov) + '&lang=fr-FR&target_lang=fr-FR';
    if (onlyTab) u += '&only_tab=' + encodeURIComponent(onlyTab) + '&tab_pages%5B' + encodeURIComponent(onlyTab) + '%5D=' + pageNum;
    const r = await fetch(u, { headers: { 'X-Requested-With': 'XMLHttpRequest' }, credentials: 'include' });
    return r.json();
  }, { prov: provider, onlyTab, pageNum });
  const sections = (data && Array.isArray(data.sections)) ? data.sections : [];
  const out = sections.map(s => ({
    key: s.tab_key || '',
    label: s.tab_label || '',
    items: (Array.isArray(s.items) ? s.items : []).map(it => ({
      title: it.title || '',
      image: abs(it.poster_url || ''),
      url: abs(it.watch_url || ''),
      description: it.description || '',
      tags: Array.isArray(it.tag_names) ? it.tag_names : [],
    })),
  }));
  console.log(JSON.stringify(out));
  await browser.close();
})();
''';
    await File(scriptPath).writeAsString(script);
    final node = await _findNode();
    final result = await Process.run(
      node,
      [scriptPath, provider, onlyTab ?? '', '$page'],
      environment: {
        'NODE_PATH': [
          '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules',
          '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules',
        ].join(':'),
      },
    );
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
    if (result.exitCode != 0) {
      throw Exception('Sections échouées: ${result.stderr}');
    }
    final decoded = jsonDecode(result.stdout as String) as List;
    final out = decoded
        .map(
          (s) => (
            key: s['key'] as String,
            label: s['label'] as String,
            items: (s['items'] as List)
                .map(
                  (e) => Story(
                    title: e['title'] as String,
                    imageUrl: e['image'] as String,
                    url: e['url'] as String,
                    description: (e['description'] as String?)?.isEmpty == true
                        ? null
                        : e['description'] as String?,
                    tags: (e['tags'] as List?)?.cast<String>() ?? const [],
                  ),
                )
                .toList(),
          ),
        )
        .where((s) => s.items.isNotEmpty)
        .toList();
    return out;
  }

  static Future<List<({String key, String label, List<Story> items})>>
  _fetchProviderSectionsWithWebView(
    String provider, {
    String? onlyTab,
    int page = 1,
  }) async {
    const origin = 'https://nartodrama.com';
    var url =
        '$origin/home/providers/sections?provider=${Uri.encodeComponent(provider)}&lang=fr-FR&target_lang=fr-FR';
    if (onlyTab != null && onlyTab.isNotEmpty) {
      url +=
          '&only_tab=${Uri.encodeComponent(onlyTab)}&tab_pages%5B${Uri.encodeComponent(onlyTab)}%5D=$page';
    }
    final data = await _fetchJsonWithWebView(url);
    final sections = (data is Map && data['sections'] is List)
        ? data['sections'] as List
        : const [];
    String abs(String? u) =>
        u == null || u.isEmpty ? '' : (u.startsWith('http') ? u : '$origin$u');
    return sections
        .map(
          (s) => (
            key: (s['tab_key'] as String?) ?? '',
            label: (s['tab_label'] as String?) ?? '',
            items: ((s['items'] as List?) ?? const [])
                .map(
                  (e) => Story(
                    title: (e['title'] as String?) ?? '',
                    imageUrl: abs(e['poster_url'] as String?),
                    url: abs(e['watch_url'] as String?),
                    description: (e['description'] as String?)?.isEmpty == true
                        ? null
                        : e['description'] as String?,
                    tags: (e['tag_names'] as List?)?.cast<String>() ?? const [],
                  ),
                )
                .toList(),
          ),
        )
        .where((s) => s.items.isNotEmpty)
        .toList();
  }
}
