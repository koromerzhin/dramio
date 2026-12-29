import 'package:flutter_test/flutter_test.dart';

import 'package:dramio/models/episode.dart';
import 'package:dramio/models/story.dart';
import 'package:dramio/services/app_settings.dart';
import 'package:dramio/services/nartodrama_service.dart';

void main() {
  group('Story', () {
    const story = Story(
      title: 'Mon histoire',
      imageUrl: 'https://nartodrama.com/poster.jpg',
      url: 'https://nartodrama.com/detail/watch/mon-histoire',
      description: 'Résumé',
      tags: ['Drama', 'Action'],
      episodeCount: 12,
      isFavorite: true,
      hasNewEpisode: true,
    );

    test('toJson/fromJson conserve toutes les propriétés', () {
      final restored = Story.fromJson(story.toJson());
      expect(restored.title, story.title);
      expect(restored.imageUrl, story.imageUrl);
      expect(restored.url, story.url);
      expect(restored.description, story.description);
      expect(restored.tags, story.tags);
      expect(restored.episodeCount, story.episodeCount);
      expect(restored.isFavorite, isTrue);
      expect(restored.hasNewEpisode, isTrue);
    });

    test('fromJson applique des valeurs par défaut sûres', () {
      final restored = Story.fromJson(const {
        'title': 'Sans extras',
        'imageUrl': '',
        'url': 'https://nartodrama.com/detail/watch/sans-extras',
      });
      expect(restored.tags, isEmpty);
      expect(restored.episodeCount, isNull);
      expect(restored.isFavorite, isFalse);
      expect(restored.hasNewEpisode, isFalse);
    });

    test('copyWith modifie uniquement les champs demandés', () {
      final updated = story.copyWith(isFavorite: false, episodeCount: 13);
      expect(updated.isFavorite, isFalse);
      expect(updated.hasNewEpisode, isTrue);
      expect(updated.episodeCount, 13);
      expect(updated.title, story.title);
    });
  });

  test('Episode construit son titre à partir du numéro', () {
    const ep = Episode(number: 7, url: 'https://cdn.example.com/7.m3u8');
    expect(ep.title, 'Épisode 7');
  });

  group('Episode', () {
    test('titre par défaut et titre personnalisé', () {
      expect(const Episode(number: 3, url: 'u').title, 'Épisode 3');
      expect(
        const Episode(
          number: 3,
          url: 'u',
          customTitle: 'Épisode 3 Doublage VF',
        ).title,
        'Épisode 3 Doublage VF',
      );
    });

    test('détecte la traduction vocale (doublage / doublé)', () {
      expect(
        const Episode(
          number: 1,
          url: 'u',
          customTitle: 'Doublage français',
        ).isDubbed,
        isTrue,
      );
      expect(isDubbedText('Version DOUBLÉE'), isTrue);
      expect(const Episode(number: 1, url: 'u').isDubbed, isFalse);
      expect(
        const Episode(
          number: 1,
          url: 'u',
          customTitle: 'Épisode 1 VOSTFR',
        ).isDubbed,
        isFalse,
      );
    });
  });

  group('NartodramaService.withDefaultLang', () {
    tearDown(() {
      AppSettings.instance.siteLang.value = 'fr-FR';
    });

    test('ajoute lang=fr-FR par défaut et conserve les autres paramètres', () {
      final out = NartodramaService.withDefaultLang(
        'https://nartodrama.com/detail/watch/slug?from=search',
      );
      final uri = Uri.parse(out);
      expect(uri.queryParameters['lang'], 'fr-FR');
      expect(uri.queryParameters['from'], 'search');
    });

    test('utilise la langue configurée dans les réglages', () {
      AppSettings.instance.siteLang.value = 'en-US';
      final out = NartodramaService.withDefaultLang(
        'https://nartodrama.com/detail/watch/slug?lang=es-ES',
      );
      expect(Uri.parse(out).queryParameters['lang'], 'en-US');
    });

    test('respecte un lang explicite et ignore les autres domaines', () {
      final explicit = NartodramaService.withDefaultLang(
        'https://nartodrama.com/detail/watch/slug',
        lang: 'pt-BR',
      );
      expect(Uri.parse(explicit).queryParameters['lang'], 'pt-BR');

      const external = 'https://cdn.example.com/video.m3u8';
      expect(NartodramaService.withDefaultLang(external), external);
    });
  });
}
