import 'package:dramio/services/share_link_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('canonicalStoryUrl strips extra params and keeps slug', () {
    expect(
      canonicalStoryUrl(
        'https://nartodrama.com/detail/watch/secrets-au-bord-de-la-piscine?lang=fr-FR&from=search',
      ),
      'https://nartodrama.com/detail/watch/secrets-au-bord-de-la-piscine?lang=fr-FR',
    );
  });

  test('buildStoryShareLink and extractStoryUrlFromShareLink round-trip', () {
    final link = buildStoryShareLink(
      'https://nartodrama.com/detail/watch/fairy-tail?lang=fr-FR&from=home',
    );
    expect(link, 'dramio://story/fairy-tail');
    expect(
      extractStoryUrlFromShareLink(link),
      'https://nartodrama.com/detail/watch/fairy-tail?lang=fr-FR',
    );
  });

  test('extractStoryUrlFromShareLink accepts direct nartodrama link and rejects garbage', () {
    expect(
      extractStoryUrlFromShareLink(
        'Regarde ça https://nartodrama.com/detail/watch/poolboy?lang=fr-FR&from=x merci',
      ),
      'https://nartodrama.com/detail/watch/poolboy?lang=fr-FR',
    );
    expect(extractStoryUrlFromShareLink('bonjour'), isNull);
    expect(
      extractStoryUrlFromShareLink('https://example.com/detail/watch/abc'),
      isNull,
    );
  });

  test('legacy query link and bare slug still resolve', () {
    expect(
      extractStoryUrlFromShareLink(
        'dramio://story?url=https%3A%2F%2Fnartodrama.com%2Fdetail%2Fwatch%2Fpoolboy%3Flang%3Dfr-FR',
      ),
      'https://nartodrama.com/detail/watch/poolboy?lang=fr-FR',
    );
    expect(
      extractStoryUrlFromShareLink('dramio://poolboy'),
      'https://nartodrama.com/detail/watch/poolboy?lang=fr-FR',
    );
  });

  test(
    'extractStoryUrlFromShareLink finds embedded dramio link in message',
    () {
      final link = buildStoryShareLink(
        'https://nartodrama.com/detail/watch/poolboy?lang=fr-FR',
      );
      expect(
        extractStoryUrlFromShareLink('Découvre ce drama : $link. À toi !'),
        'https://nartodrama.com/detail/watch/poolboy?lang=fr-FR',
      );
    },
  );

  test('buildStoryQrLink produces https App Link and round-trips', () {
    final link = buildStoryQrLink(
      'https://nartodrama.com/detail/watch/fairy-tail?lang=fr-FR&from=home',
    );
    expect(link, 'https://koromerzhin.github.io/dramio/s/?slug=fairy-tail');
    expect(
      extractStoryUrlFromShareLink(link),
      'https://nartodrama.com/detail/watch/fairy-tail?lang=fr-FR',
    );
    expect(
      extractStoryUrlFromShareLink('Regarde : $link !'),
      'https://nartodrama.com/detail/watch/fairy-tail?lang=fr-FR',
    );
  });
}
