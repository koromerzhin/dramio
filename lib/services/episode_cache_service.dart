import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/episode.dart';

class EpisodeCacheService {
  static String _key(String url) => 'cached_episodes_${url.hashCode}';

  static Future<List<Episode>?> load(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key(url));
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      final list = decoded;
      return list
          .map((e) => Episode(
                number: ((e as Map)['n'] as num).toInt(),
                url: e['u'] as String,
              ))
          .toList();
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(String url, List<Episode> episodes) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(episodes.map((e) => {'n': e.number, 'u': e.url}).toList());
    await prefs.setString(_key(url), encoded);
  }

  static Future<void> clear(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key(url));
  }
}
