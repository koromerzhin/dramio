import 'package:flutter_test/flutter_test.dart';
import 'package:dramio/services/genre_mapper.dart';

void main() {
  group('GenreMapper', () {
    test('infers canonical genres from French and English tags', () {
      expect(GenreMapper.inferFromTags(['#Drama', 'Comédie']), ['Comedy', 'Drama']);
      expect(GenreMapper.inferFromTags(['Aventure', 'Sci-Fi', 'LGBTQ+']), ['Adventure', 'Sci-Fi']);
    });

    test('deduplicates and sorts inferred genres', () {
      final g = GenreMapper.inferFromTags(['Drame', 'Drama', 'Action']);
      expect(g, ['Action', 'Drama']);
    });

    test('normalizes accents and punctuation', () {
      expect(GenreMapper.normalize('Comédie !'), 'comedie');
      expect(GenreMapper.canonicalFor('Science-Fiction'), 'Sci-Fi');
      expect(GenreMapper.canonicalFor('Tag sans genre'), isNull);
    });
  });
}
