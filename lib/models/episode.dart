bool isDubbedText(String? text) {
  if (text == null) {
    return false;
  }
  final t = text.toLowerCase();
  return t.contains('doublage') || t.contains('doublé');
}

String? normalizeSubtitleUrl(dynamic value) {
  if (value is! String) {
    return null;
  }
  final v = value.trim();
  return v.isEmpty ? null : v;
}

/// Extension de fichier locale pour un sous-titre distant (srt par défaut).
String subtitleFileExtension(String? url) {
  if (url == null) {
    return 'srt';
  }
  final path = url.split('?').first.toLowerCase();
  return path.endsWith('.vtt') ? 'vtt' : 'srt';
}

class Episode {
  const Episode({
    required this.number,
    required this.url,
    this.customTitle,
    this.subtitleUrl,
  });

  final int number;
  final String url;
  final String? customTitle;
  final String? subtitleUrl;

  Episode copyWith({
    int? number,
    String? url,
    String? customTitle,
    String? subtitleUrl,
  }) {
    return Episode(
      number: number ?? this.number,
      url: url ?? this.url,
      customTitle: customTitle ?? this.customTitle,
      subtitleUrl: subtitleUrl ?? this.subtitleUrl,
    );
  }

  String get title {
    final t = customTitle;
    return (t != null && t.isNotEmpty) ? t : 'Épisode $number';
  }

  bool get isDubbed => isDubbedText(customTitle);
}
