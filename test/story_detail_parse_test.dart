import 'package:dramio/services/nartodrama_service.dart';
import 'package:flutter_test/flutter_test.dart';

String _pad(String s) => s + (' ' * (51000 - s.length));

void main() {
  test('parseStoryDetailHtml reads Total DB count, tags, description, poster', () {
    const html = '''
<html><head><meta property="og:image" content="/assets/poster/1010295.jpg"></head>
<body>
<h1 class="movie-title">Fairy Tail (2011)</h1>
<p class="movie-sub"> <!-- Playable: 567 | Total DB: 730 --> 730 Épisodes </p>
<div class="movie-tags"><a class="movie-tag-pill" href="/tag/drama">#Drama</a></div>
<div class="movie-desc">Lucy, an aspiring Celestial Wizard.</div>
</body></html>''';
    final d = NartodramaService.parseStoryDetailHtml(_pad(html), 'https://nartodrama.com/detail/watch/fairy-tail?lang=fr-FR');
    expect(d, isNotNull);
    expect(d!.story.title, 'Fairy Tail (2011)');
    expect(d.story.episodeCount, 730);
    expect(d.story.tags, ['Drama']);
    expect(d.story.description, 'Lucy, an aspiring Celestial Wizard.');
    expect(d.story.imageUrl, '/assets/poster/1010295.jpg');
  });

  test('parseStoryDetailHtml falls back to N Épisodes when Total DB absent', () {
    const html = '''
<p class="movie-sub">36 Épisodes</p>
<h1 class="movie-title">(Doublage) Titre &amp; Co</h1>
<div class="movie-tags"> </div>''';
    final d = NartodramaService.parseStoryDetailHtml(_pad(html), 'https://nartodrama.com/detail/watch/x');
    expect(d, isNotNull);
    expect(d!.story.title, '(Doublage) Titre & Co');
    expect(d.story.episodeCount, 36);
    expect(d.story.tags, isEmpty);
  });

  test('parseStoryDetailHtml rejects challenge pages', () {
    expect(NartodramaService.parseStoryDetailHtml('<html>Checking your browser...</html>', 'u'), isNull);
  });
}
