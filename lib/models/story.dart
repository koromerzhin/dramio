class Story {
  const Story({
    required this.title,
    required this.imageUrl,
    required this.url,
    this.description,
    this.tags = const [],
  });

  final String title;
  final String imageUrl;
  final String url;
  final String? description;
  final List<String> tags;

  Story copyWith({String? description, List<String>? tags}) => Story(
        title: title,
        imageUrl: imageUrl,
        url: url,
        description: description ?? this.description,
        tags: tags ?? this.tags,
      );
}
