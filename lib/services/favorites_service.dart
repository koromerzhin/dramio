import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/story.dart';

class FavoritesService {
  static const _key = 'favorite_stories';

  static Future<List<Story>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_key) ?? const [];
    final out = <Story>[];
    for (final s in raw) {
      try {
        out.add(Story.fromJson(jsonDecode(s) as Map<String, dynamic>));
      } catch (_) {}
    }
    return out;
  }

  static Future<Set<String>> urls() async {
    final list = await load();
    return list.map((s) => s.url).toSet();
  }

  static Future<void> add(Story story) async {
    final list = await load();
    if (list.any((s) => s.url == story.url)) return;
    list.insert(0, story);
    await _save(list);
  }

  static Future<void> remove(String url) async {
    final list = await load();
    list.removeWhere((s) => s.url == url);
    await _save(list);
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }

  static Future<bool> isFavorite(String url) async {
    final set = await urls();
    return set.contains(url);
  }

  static Future<void> _save(List<Story> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, list.map((s) => jsonEncode(s.toJson())).toList());
  }
}
