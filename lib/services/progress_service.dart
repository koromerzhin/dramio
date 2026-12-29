import '../services/database_service.dart';

bool isEpisodeFinished(int positionSeconds, int durationSeconds) {
  if (durationSeconds <= 0) return false;
  final remaining = durationSeconds - positionSeconds;
  return remaining <= 15 || positionSeconds >= durationSeconds * 0.95;
}

class ProgressService {
  static Future<Map<String, int>?> load(String url) =>
      DatabaseService.instance.loadProgress(url);

  static Future<int> loadEpisode(String url, int episode) =>
      DatabaseService.instance.loadEpisodeProgress(url, episode);

  static Future<Map<int, int>> loadAll(String url) =>
      DatabaseService.instance.loadAllEpisodeProgress(url);

  static Future<void> save(String url, int episode, int positionSeconds) =>
      DatabaseService.instance.saveProgress(url, episode, positionSeconds);

  static Future<void> clear(String url) async {
    final db = await DatabaseService.instance.db;
    await db.delete('progress', where: 'story_url = ?', whereArgs: [url]);
  }
}
