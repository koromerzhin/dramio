bool isDubbedText(String? text) {
  if (text == null) {
    return false;
  }
  final t = text.toLowerCase();
  return t.contains('doublage') || t.contains('doublé');
}

class Episode {
  const Episode({required this.number, required this.url, this.customTitle});

  final int number;
  final String url;
  final String? customTitle;

  String get title {
    final t = customTitle;
    return (t != null && t.isNotEmpty) ? t : 'Épisode $number';
  }

  bool get isDubbed => isDubbedText(customTitle);
}
