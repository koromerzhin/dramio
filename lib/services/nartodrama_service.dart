import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../models/episode.dart';
import '../models/story.dart';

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

  // ---------- Catalogue des histoires (page d'accueil) ----------
  static Future<List<Story>> fetchStories() async {
    if (!kIsWeb && Platform.isLinux) {
      return _fetchStoriesWithNode();
    }
    return _fetchStoriesWithWebView();
  }

  static Future<List<Story>> _fetchStoriesWithNode() async {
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
  await page.goto(origin + '/?lang=fr-FR', { waitUntil: 'domcontentloaded', timeout: 60000 });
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
  console.log(JSON.stringify(stories));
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
    try { tmp.deleteSync(recursive: true); } catch (_) {}
    if (result.exitCode != 0) {
      throw Exception('Catalogue échoué: ${result.stderr}');
    }
    final decoded = jsonDecode(result.stdout as String) as List;
    return decoded
        .map((e) => Story(
              title: e['title'] as String,
              imageUrl: e['image'] as String,
              url: e['url'] as String,
              description: e['description'] as String?,
            ))
        .toList();
  }

  static Future<List<Story>> _fetchStoriesWithWebView() async {
    final completer = Completer<List<Story>>();
    HeadlessInAppWebView? headless;
    headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri('https://nartodrama.com/?lang=fr-FR')),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        userAgent:
            'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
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
  return JSON.stringify(stories);
})();
''';
        try {
          final raw = await controller.evaluateJavascript(source: js);
          final decoded = raw is String ? jsonDecode(raw) : raw;
          if (decoded == null) {
            completer.completeError(Exception('Catalogue vide (null)'));
            return;
          }
          final list = (decoded as List)
              .map((e) => Story(
                    title: e['title'] as String,
                    imageUrl: e['image'] as String,
                    url: e['url'] as String,
                    description: e['description'] as String?,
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
      final stories = await completer.future.timeout(const Duration(minutes: 2));
      return stories;
    } finally {
      await headless.dispose();
    }
  }

  // ---------- Détail d'une histoire (description + tags) ----------
  static Future<Story> fetchStoryDetail(String url) async {
    if (!kIsWeb && Platform.isLinux) {
      return _fetchStoryDetailWithNode(url);
    }
    return _fetchStoryDetailWithWebView(url);
  }

  static Future<Story> _fetchStoryDetailWithNode(String url) async {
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
  await page.goto(inputUrl, { waitUntil: 'domcontentloaded', timeout: 60000 });
  await page.waitForTimeout(5000);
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
  console.log(JSON.stringify({ title: title || '', image, url: inputUrl, description: description || '', tags }));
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
    try { tmp.deleteSync(recursive: true); } catch (_) {}
    if (result.exitCode != 0) {
      throw Exception('Détail échoué: ${result.stderr}');
    }
    final decoded = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    return Story(
      title: decoded['title'] as String,
      imageUrl: decoded['image'] as String,
      url: decoded['url'] as String,
      description: (decoded['description'] as String?)?.isEmpty == true ? null : decoded['description'] as String?,
      tags: (decoded['tags'] as List).cast<String>(),
    );
  }

  static Future<Story> _fetchStoryDetailWithWebView(String url) async {
    final completer = Completer<Story>();
    HeadlessInAppWebView? headless;
    headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(url)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        userAgent:
            'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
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
  return JSON.stringify({title:title||'', image:image||'', url: location.href, description:description||'', tags:tags});
})();
''';
        try {
          final raw = await controller.evaluateJavascript(source: js);
          final decoded = raw is String ? jsonDecode(raw) : raw;
          final m = decoded as Map<String, dynamic>;
          completer.complete(Story(
            title: m['title'] as String,
            imageUrl: m['image'] as String,
            url: m['url'] as String,
            description: (m['description'] as String?)?.isEmpty == true ? null : m['description'] as String?,
            tags: (m['tags'] as List).cast<String>(),
          ));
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
      return await completer.future.timeout(const Duration(minutes: 2));
    } finally {
      await headless.dispose();
    }
  }
}