/// Correspondance entre tags d'histoire / libellés multilingues et genres propres.
class GenreMapper {
  GenreMapper._();

  /// Genres locaux du site : nom affiché -> slug `/genre/<slug>`.
  static const Map<String, String> slugs = {
    'Drama': 'drama',
    'Modern Drama': 'modern-drama',
    'Action': 'action',
    'Comedy': 'comedy',
    'Adventure': 'adventure',
    'Romance': 'romance',
    'Anime': 'anime',
    'Thriller': 'thriller',
    'Horror': 'horror',
    'Crime': 'crime',
    'Fantasy': 'fantasy',
    'Sci-Fi': 'sci-fi',
    'Animation': 'animation',
    'Mystery': 'mystery',
    'Family': 'family',
    'Documentary': 'documentary',
    'Biography': 'biography',
    'Sport': 'sport',
    'Music': 'music',
    'War': 'war',
    'Short': 'short',
    'History': 'history',
    'Adult': 'adult',
  };

  static const Map<String, String> _aliases = {
    'drama': 'Drama',
    'drame': 'Drama',
    'modern drama': 'Modern Drama',
    'moden drama': 'Modern Drama',
    'drame moderne': 'Modern Drama',
    'drama moderno': 'Modern Drama',
    'action': 'Action',
    'accion': 'Action',
    'comedy': 'Comedy',
    'comedie': 'Comedy',
    'comedia': 'Comedy',
    'komedi': 'Comedy',
    'adventure': 'Adventure',
    'aventure': 'Adventure',
    'aventura': 'Adventure',
    'romance': 'Romance',
    'anime': 'Anime',
    'thriller': 'Thriller',
    'suspense': 'Thriller',
    'suspenso': 'Thriller',
    'horror': 'Horror',
    'horreur': 'Horror',
    'crime': 'Crime',
    'fantasy': 'Fantasy',
    'fantaisie': 'Fantasy',
    'fantasia': 'Fantasy',
    'fantastique': 'Fantasy',
    'sci fi': 'Sci-Fi',
    'scifi': 'Sci-Fi',
    'science fiction': 'Sci-Fi',
    'ciencia ficcion': 'Sci-Fi',
    'animation': 'Animation',
    'mystery': 'Mystery',
    'mystere': 'Mystery',
    'misterio': 'Mystery',
    'family': 'Family',
    'famille': 'Family',
    'familia': 'Family',
    'documentary': 'Documentary',
    'documentaire': 'Documentary',
    'documental': 'Documentary',
    'biography': 'Biography',
    'biographie': 'Biography',
    'biografia': 'Biography',
    'sport': 'Sport',
    'sports': 'Sport',
    'music': 'Music',
    'musique': 'Music',
    'musica': 'Music',
    'war': 'War',
    'guerre': 'War',
    'guerra': 'War',
    'short': 'Short',
    'history': 'History',
    'histoire': 'History',
    'historia': 'History',
    'adult': 'Adult',
    'adulte': 'Adult',
  };

  static String normalize(String input) {
    var s = input.toLowerCase().trim();
    const accents = {
      'à': 'a', 'â': 'a', 'ä': 'a', 'á': 'a',
      'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
      'î': 'i', 'ï': 'i', 'í': 'i',
      'ô': 'o', 'ö': 'o', 'ó': 'o', 'õ': 'o',
      'ù': 'u', 'û': 'u', 'ü': 'u', 'ú': 'u',
      'ç': 'c', 'ñ': 'n',
    };
    accents.forEach((k, v) => s = s.replaceAll(k, v));
    s = s.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
    return s.replaceAll(RegExp(r'\s+'), ' ');
  }

  static String? canonicalFor(String tagOrGenre) {
    final clean = tagOrGenre.trim().replaceFirst(RegExp(r'^#'), '');
    if (clean.isEmpty) return null;
    return _aliases[normalize(clean)];
  }

  static List<String> inferFromTags(Iterable<String> tags) {
    final out = <String>{};
    for (final t in tags) {
      final g = canonicalFor(t);
      if (g != null) out.add(g);
    }
    final list = out.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }
}
