import '../services/database_service.dart';

class WatchedService {
  static Future<Set<String>> load() => DatabaseService.instance.watchedUrls();

  static Future<bool> isWatched(String url) =>
      DatabaseService.instance.isWatched(url);

  static Future<void> markWatched(String url) =>
      DatabaseService.instance.markWatched(url);

  static Future<void> unmarkWatched(String url) =>
      DatabaseService.instance.unmarkWatched(url);

  static Future<void> clear() async {
    final db = await DatabaseService.instance.db;
    await db.update('episodes', {'watched': 0});
  }
}
