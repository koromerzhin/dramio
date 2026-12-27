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

  Story copyWith({String? title, String? imageUrl, String? url, String? description, List<String>? tags}) => Story(
        title: title ?? this.title,
        imageUrl: imageUrl ?? this.imageUrl,
        url: url ?? this.url,
        description: description ?? this.description,
        tags: tags ?? this.tags,
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'imageUrl': imageUrl,
        'url': url,
        'description': description,
        'tags': tags,
      };

  factory Story.fromJson(Map<String, dynamic> json) => Story(
        title: json['title'] as String,
        imageUrl: json['imageUrl'] as String,
        url: json['url'] as String,
        description: json['description'] as String?,
        tags: (json['tags'] as List?)?.cast<String>() ?? const [],
      );
}
