import 'story.dart';

class CatalogData {
  const CatalogData({
    this.stories = const [],
    this.tags = const [],
    this.genres = const [],
    this.providers = const [],
    this.storyGenres = const {},
    this.storyProviders = const {},
  });

  final List<Story> stories;
  final List<String> tags;
  final List<String> genres;
  final List<String> providers;
  final Map<String, List<String>> storyGenres;
  final Map<String, List<String>> storyProviders;
}

class CatalogCard {
  const CatalogCard({
    required this.story,
    this.genres = const [],
    this.tags = const [],
  });

  final Story story;
  final List<String> genres;
  final List<String> tags;

  CatalogCard merge(CatalogCard other) {
    final gs = <String>{...genres, ...other.genres}.toList()..sort();
    final ts = <String>{...tags, ...other.tags}.toList()..sort();
    return CatalogCard(
      story: story.copyWith(
        imageUrl: story.imageUrl.isNotEmpty ? story.imageUrl : other.story.imageUrl,
        episodeCount: story.episodeCount ?? other.story.episodeCount,
      ),
      genres: gs,
      tags: ts,
    );
  }
}

class StoryDetail {
  const StoryDetail({
    required this.story,
    this.tags = const [],
    this.genres = const [],
    this.providers = const [],
    this.provider,
    this.storyGenres = const [],
  });

  final Story story;
  final List<String> tags;
  final List<String> genres;
  final List<String> providers;
  final String? provider;

  /// Genres propres à cette histoire (contrairement à [genres] qui liste le site).
  final List<String> storyGenres;
}
