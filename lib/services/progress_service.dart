import '../services/database_service.dart';

class ProgressService {
  static Future<Map<String, int>?> load(String url) => DatabaseService.instance.loadProgress(url);

  static Future<void> save(String url, int episode, int positionSeconds) =>
      DatabaseService.instance.saveProgress(url, episode, positionSeconds);

  static Future<void> clear(String url) async {
    final db = await DatabaseService.instance.db;
    await db.delete('progress', where: 'story_url = ?', whereArgs: [url]);
  }
}
