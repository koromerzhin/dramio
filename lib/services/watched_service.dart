import 'package:shared_preferences/shared_preferences.dart';

class WatchedService {
  static const _key = 'watched_episode_urls';

  static Future<Set<String>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_key) ?? const []).toSet();
  }

  static Future<bool> isWatched(String url) async {
    final set = await load();
    return set.contains(url);
  }

  static Future<void> markWatched(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final set = (prefs.getStringList(_key) ?? const []).toSet();
    if (set.add(url)) {
      await prefs.setStringList(_key, set.toList());
    }
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}
