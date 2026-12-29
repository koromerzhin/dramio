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
    expect(link, startsWith('dramio://story?'));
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
}
