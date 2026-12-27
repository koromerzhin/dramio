class Story {
  const Story({
    required this.title,
    required this.imageUrl,
    required this.url,
    this.description,
  });

  final String title;
  final String imageUrl;
  final String url;
  final String? description;

  Story copyWith({String? description}) => Story(
        title: title,
        imageUrl: imageUrl,
        url: url,
        description: description ?? this.description,
      );
}
