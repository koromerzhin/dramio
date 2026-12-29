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
