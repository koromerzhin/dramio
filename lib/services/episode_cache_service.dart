import '../models/episode.dart';
import '../services/database_service.dart';

class EpisodeCacheService {
  static Future<List<Episode>?> load(String url) async {
    final list = await DatabaseService.instance.loadEpisodes(url);
    if (list.isEmpty) return null;
    return list;
  }

  static Future<void> save(String url, List<Episode> episodes) =>
      DatabaseService.instance.saveEpisodes(url, episodes);

  static Future<void> saveOne(String url, Episode episode) =>
      DatabaseService.instance.saveEpisode(url, episode);

  static Future<void> clear(String url) async {
    final db = await DatabaseService.instance.db;
    await db.delete('episodes', where: 'story_url = ?', whereArgs: [url]);
  }
}
