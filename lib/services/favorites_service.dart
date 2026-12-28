import '../models/story.dart';
import '../models/episode.dart';
import 'database_service.dart';
import 'episode_cache_service.dart';
import 'nartodrama_service.dart';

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

  /// Récupère et enregistre les données des épisodes d'une histoire favorite.
  static Future<int> fetchAndStoreEpisodes(Story story, {void Function(Episode)? onEpisode}) async {
    var fetched = <Episode>[];
    try {
      fetched = await NartodramaService.extract(
        story.url,
        onEpisode: (ep) {
          EpisodeCacheService.saveOne(story.url, ep);
          onEpisode?.call(ep);
        },
      );
      if (fetched.isNotEmpty) {
        await EpisodeCacheService.save(story.url, fetched);
      }
    } catch (_) {}
    final stored = await DatabaseService.instance.loadEpisodes(story.url);
    final count = stored.length > fetched.length ? stored.length : fetched.length;
    final episodeCount = count > (story.episodeCount ?? 0) ? count : (story.episodeCount ?? 0);
    if (episodeCount > 0) {
      await DatabaseService.instance.updateEpisodeCount(story.url, episodeCount);
    }
    DatabaseService.changeNotifier.value++;
    return stored.length;
  }

  static Future<void> clear() async {
    final db = await DatabaseService.instance.db;
    await db.update('stories', {'is_favorite': 0});
  }

  static Future<bool> isFavorite(String url) => DatabaseService.instance.isFavorite(url);
}
