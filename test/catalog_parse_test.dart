import 'package:flutter_test/flutter_test.dart';
import 'package:dramio/services/nartodrama_service.dart';

void main() {
  test('parseCatalogCards extracts local cards with genres, image and episode count', () {
    const html = '''
<html><body>
<article class="card" data-watch-url="https://nartodrama.com/detail/watch/99-women?lang=fr-FR&amp;from=home" data-movie-title="99 Women (1969)">
  <div class="poster-wrap">
    <div class="episode-badge">Ép 1</div>
    <div class="poster-tags">
      <a class="movie-tag movie-genre" href="https://nartodrama.com/genre/drama?lang=fr-FR">#Drama</a>
      <a class="movie-tag movie-genre" href="https://nartodrama.com/genre/horror?lang=fr-FR">#Horror</a>
    </div>
    <img class="poster" src="/assets/poster/178641.jpg" alt="99 Women" />
  </div>
  <div class="body"><h3 class="title">99 Women (1969)</h3></div>
</article>
<article class="card" data-watch-url="https://nartodrama.com/search/import?provider=anyreel" data-movie-title="Provider Only">
  <img class="poster" src="https://cdn.example.com/p.jpg" />
</article>
<article class="card" data-watch-url="https://nartodrama.com/detail/watch/test-show" data-movie-title="Titre &amp; Suite">
  <div class="episode-badge">Ép 25</div>
  <a class="movie-tag movie-genre" href="https://nartodrama.com/genre/action?lang=fr-FR">#Action</a>
  <a class="movie-tag" href="https://nartodrama.com/tag/vampires">#Vampires</a>
  <img class="poster" src="https://img.example.com/1.jpg" />
</article>
</body></html>
''';
    final cards = NartodramaService.parseCatalogCards(html);
    expect(cards, hasLength(2));

    expect(cards[0].story.url, 'https://nartodrama.com/detail/watch/99-women?lang=fr-FR');
    expect(cards[0].story.title, '99 Women (1969)');
    expect(cards[0].story.imageUrl, 'https://nartodrama.com/assets/poster/178641.jpg');
    expect(cards[0].story.episodeCount, 1);
    expect(cards[0].genres, ['Drama', 'Horror']);

    expect(cards[1].story.title, 'Titre & Suite');
    expect(cards[1].story.episodeCount, 25);
    expect(cards[1].genres, ['Action']);
    expect(cards[1].tags, ['Vampires']);
  });
}
