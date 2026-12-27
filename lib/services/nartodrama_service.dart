import 'dart:async';
import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../models/episode.dart';

class NartodramaService {
  /// Extrait les play_url de tous les épisodes d'une série nartodrama.
  /// [seriesUrl] : URL du type https://nartodrama.com/detail/watch/{slug}[/{ep}][?lang=fr-FR]
  static Future<List<Episode>> extract(String seriesUrl) async {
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
        // laisse Cloudflare + page se charger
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