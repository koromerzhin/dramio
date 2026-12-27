import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../models/episode.dart';

class NartodramaService {
  static Future<List<Episode>> extract(String seriesUrl) async {
    if (!kIsWeb && Platform.isLinux) {
      return _extractWithNodeRuntime(seriesUrl);
    }
    return _extractWithWebView(seriesUrl);
  }

  // ---------- Linux : extraction via Playwright (runtime Node) ----------
  // Pas de fichier externe : le script est généré à la volée par l'app.
  static Future<List<Episode>> _extractWithNodeRuntime(String seriesUrl) async {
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

const input = process.argv[2];
const u = new URL(input);
const m = u.pathname.match(/\/detail\/watch\/([^/]+)/);
if (!m) { console.error('bad url'); process.exit(1); }
const slug = decodeURIComponent(m[1]);
const lang = u.searchParams.get('lang') || 'fr-FR';
const origin = u.origin;

(async () => {
  const exeCandidates = [
    process.env.CHROME_PATH,
    '/home/koromerzhin/.cache/ms-playwright/chromium-1254/chrome-linux64/chrome',
    '/home/koromerzhin/.cache/ms-playwright/chromium-1248/chrome-linux64/chrome',
    '/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser',
  ];
  let exe = null;
  for (const c of exeCandidates) { if (c && fs.existsSync(c)) { exe = c; break; } }
  const browser = await chr.launch({ headless: true, ...(exe ? { executablePath: exe } : {}) });
  const context = await browser.newContext({ userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36', locale: lang });
  const page = await context.newPage();
  const startUrl = `${origin}/detail/watch/${slug}/1?lang=${encodeURIComponent(lang)}`;
  await page.goto(startUrl, { waitUntil: 'domcontentloaded', timeout: 60000 });
  await page.waitForTimeout(6000);
  await page.evaluate(() => { try { if (window.Swal) window.Swal.close(); } catch (e) {} document.querySelectorAll('.swal2-container').forEach(e => e.remove()); });
  const html = await page.content();
  const i = html.indexOf('eyJtb3ZpZV9pZCI');
  if (i < 0) { console.error('token not found'); await browser.close(); process.exit(1); }
  let j = i;
  while (j < html.length && !'"&<> '.includes(html[j])) j++;
  const token = html.slice(i, j);
  const countUrl = `${origin}/e/rs/detail/watch/${slug}/check-new-episodes?lang=${encodeURIComponent(lang)}`;
  const countRes = await page.evaluate(async (u) => { const r = await fetch(u, { credentials: 'include' }); return r.json(); }, countUrl);
  const total = countRes.current_count || countRes.new_count || countRes.api_count;
  if (!total) { console.error('no count'); await browser.close(); process.exit(1); }
  const results = [];
  for (let ep = 1; ep <= total; ep++) {
    const apiUrl = `${origin}/e/rs/detail/watch/${slug}/${ep}/refresh-source?lang=${encodeURIComponent(lang)}&rs_ctx=${encodeURIComponent(token)}&force=1`;
    const data = await page.evaluate(async (u) => { const r = await fetch(u, { credentials: 'include' }); return r.json(); }, apiUrl);
    if (data && data.play_url) results.push({ ep, url: data.play_url });
    await new Promise(r => setTimeout(r, 150));
  }
  await browser.close();
  console.log(JSON.stringify(results));
})();
''';

    await File(scriptPath).writeAsString(script);
    final node = await _findNode();
    final result = await Process.run(
      node,
      [scriptPath, seriesUrl],
      environment: {
        'NODE_PATH': [
          '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules',
          '/home/koromerzhin/dvp/koromerzhin/retroverse/node_modules',
        ].join(':'),
      },
    );
    try { tmp.deleteSync(recursive: true); } catch (_) {}

    if (result.exitCode != 0) {
      throw Exception('Extraction échouée: ${result.stderr}');
    }
    final decoded = jsonDecode(result.stdout as String) as List;
    return decoded
        .map((e) => Episode(number: (e['ep'] as num).toInt(), url: e['url'] as String))
        .toList();
  }

  static Future<String> _findNode() async {
    for (final cand in ['node', '/usr/bin/node', '/usr/local/bin/node', '/home/koromerzhin/.nvm/versions/node/v26.15.1/bin/node']) {
      try {
        final r = await Process.run(cand, ['--version']);
        if (r.exitCode == 0) return cand;
      } catch (_) {}
    }
    throw Exception('Node.js introuvable');
  }

  // ---------- Autres plateformes : WebView ----------
  static Future<List<Episode>> _extractWithWebView(String seriesUrl) async {
    final uri = Uri.parse(seriesUrl);
    final m = RegExp(r'/detail/watch/([^/]+)').firstMatch(uri.path);
    if (m == null) {
      throw Exception('URL invalide : chemin /detail/watch/{slug} attendu');
    }
    final slug = Uri.decodeComponent(m.group(1)!);
    final lang = uri.queryParameters['lang'] ?? 'fr-FR';
    final origin = '${uri.scheme}://${uri.host}';
    final startUrl = '$origin/detail/watch/$slug/1?lang=${Uri.encodeComponent(lang)}';

    final completer = Completer<List<Episode>>();
    HeadlessInAppWebView? headless;

    headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(startUrl)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        userAgent:
            'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
      ),
      onLoadStop: (controller, url) async {
        if (completer.isCompleted) return;
        await Future.delayed(const Duration(seconds: 6));
        if (completer.isCompleted) return;

        final js = '''
(async function(slug, lang) {
  try { if (window.Swal) window.Swal.close(); } catch (e) {}
  document.querySelectorAll('.swal2-container').forEach(e => e.remove());
  const html = document.documentElement.outerHTML;
  const i = html.indexOf('eyJtb3ZpZV9pZCI');
  if (i < 0) return JSON.stringify({error:'token not found'});
  let j = i;
  while (j < html.length && !'"&<> '.includes(html[j])) j++;
  const token = html.slice(i, j);
  const origin = location.origin;
  const countUrl = origin + '/e/rs/detail/watch/' + encodeURIComponent(slug) + '/check-new-episodes?lang=' + encodeURIComponent(lang);
  let countRes;
  try { countRes = await fetch(countUrl, {credentials:'include'}); }
  catch (e) { return JSON.stringify({error:'count fetch failed: ' + e}); }
  const countJson = await countRes.json();
  const total = countJson.current_count || countJson.new_count || countJson.api_count;
  if (!total) return JSON.stringify({error:'no episode count', debug: countJson});
  const results = [];
  for (let ep = 1; ep <= total; ep++) {
    const apiUrl = origin + '/e/rs/detail/watch/' + encodeURIComponent(slug) + '/' + ep + '/refresh-source?lang=' + encodeURIComponent(lang) + '&rs_ctx=' + encodeURIComponent(token) + '&force=1';
    try {
      const r = await fetch(apiUrl, {credentials:'include'});
      const data = await r.json();
      if (data && data.play_url) results.push({ep: ep, url: data.play_url});
    } catch (e) {}
    await new Promise(r => setTimeout(r, 150));
  }
  return JSON.stringify({total: total, results: results});
})(${jsonEncode(slug)}, ${jsonEncode(lang)});
''';

        try {
          final raw = await controller.evaluateJavascript(source: js);
          final decoded = raw is String ? jsonDecode(raw) : raw;
          if (decoded is Map && decoded['error'] != null) {
            completer.completeError(Exception(decoded['error'].toString()));
            return;
          }
          if (decoded == null) {
            completer.completeError(Exception('Extraction vide (null)'));
            return;
          }
          final list = (decoded['results'] as List)
              .map((e) => Episode(
                    number: (e['ep'] as num).toInt(),
                    url: e['url'] as String,
                  ))
              .toList();
          completer.complete(list);
        } catch (e) {
          completer.completeError(e);
        }
      },
      onReceivedError: (controller, request, error) {
        if (!completer.isCompleted) {
          completer.completeError(Exception('WebView error: ${error.description}'));
        }
      },
    );

    await headless.run();
    try {
      final episodes = await completer.future.timeout(const Duration(minutes: 5));
      return episodes;
    } finally {
      await headless.dispose();
    }
  }
}