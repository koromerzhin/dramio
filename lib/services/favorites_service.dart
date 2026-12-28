import '../models/story.dart';
import '../services/database_service.dart';

class FavoritesService {
  static Future<List<Story>> load() => DatabaseService.instance.getFavorites();

  static Future<Set<String>> urls() async {
    final list = await load();
    return list.map((s) => s.url).toSet();
  }

  static Future<void> add(Story story) async {
    await DatabaseService.instance.upsertStory(null, story, isFavorite: true);
  }

  static Future<void> remove(String url) => DatabaseService.instance.setFavorite(url, false);

  static Future<void> clear() async {
    final db = await DatabaseService.instance.db;
    await db.update('stories', {'is_favorite': 0});
  }

  static Future<bool> isFavorite(String url) => DatabaseService.instance.isFavorite(url);
}
