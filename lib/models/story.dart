class Story {
  const Story({
    required this.title,
    required this.imageUrl,
    required this.url,
    this.description,
    this.tags = const [],
    this.episodeCount,
    this.isFavorite = false,
    this.hasNewEpisode = false,
  });

  final String title;
  final String imageUrl;
  final String url;
  final String? description;
  final List<String> tags;
  final int? episodeCount;
  final bool isFavorite;
  final bool hasNewEpisode;

  Story copyWith({String? title, String? imageUrl, String? url, String? description, List<String>? tags, int? episodeCount, bool? isFavorite, bool? hasNewEpisode}) => Story(
        title: title ?? this.title,
        imageUrl: imageUrl ?? this.imageUrl,
        url: url ?? this.url,
        description: description ?? this.description,
        tags: tags ?? this.tags,
        episodeCount: episodeCount ?? this.episodeCount,
        isFavorite: isFavorite ?? this.isFavorite,
        hasNewEpisode: hasNewEpisode ?? this.hasNewEpisode,
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'imageUrl': imageUrl,
        'url': url,
        'description': description,
        'tags': tags,
        'episodeCount': episodeCount,
        'isFavorite': isFavorite,
        'hasNewEpisode': hasNewEpisode,
      };

  factory Story.fromJson(Map<String, dynamic> json) => Story(
        title: json['title'] as String,
        imageUrl: json['imageUrl'] as String,
        url: json['url'] as String,
        description: json['description'] as String?,
        tags: (json['tags'] as List?)?.cast<String>() ?? const [],
        episodeCount: (json['episodeCount'] as num?)?.toInt(),
        isFavorite: (json['isFavorite'] as bool?) ?? false,
        hasNewEpisode: (json['hasNewEpisode'] as bool?) ?? false,
      );
}
