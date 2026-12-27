import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class ProgressService {
  static String _key(String url) => 'story_progress_${url.hashCode}';

  /// Retourne {episode, position} ou null.
  static Future<Map<String, int>?> load(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key(url));
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return {
        'episode': (m['episode'] as num).toInt(),
        'position': (m['position'] as num).toInt(),
      };
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(String url, int episode, int positionSeconds) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key(url),
      jsonEncode({'episode': episode, 'position': positionSeconds}),
    );
  }

  static Future<void> clear(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key(url));
  }
}
