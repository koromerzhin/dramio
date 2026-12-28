import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_settings.dart';
import 'database_service.dart';

class NotificationService {
  static const MethodChannel _channel = MethodChannel('dramio/notifications');
  static const String _prefKey = 'notif_bg_enabled';

  static bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  static Future<void> init() async {
    await requestPermission();
    final enabled = await isBackgroundEnabled();
    await setBackgroundEnabled(enabled);
  }

  static Future<void> requestPermission() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod('requestPermission');
    } catch (_) {}
  }

  static Future<bool> isBackgroundEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefKey) ?? true;
  }

  static Future<void> setBackgroundEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefKey, enabled);
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod('setBackgroundCheck', {
        'enabled': enabled,
        'minutes': AppSettings.instance.checkMinutes.value,
        'dbPath': await DatabaseService.instance.dbPath,
      });
    } catch (_) {}
  }

  static Future<void> setCheckIntervalMinutes(int minutes) async {
    await AppSettings.instance.setCheckMinutes(minutes);
    final enabled = await isBackgroundEnabled();
    await setBackgroundEnabled(enabled);
  }

  static Future<void> show({required String title, required String body}) async {
    if (_isAndroid) {
      try {
        await _channel.invokeMethod('showNotification', {'title': title, 'body': body});
      } catch (_) {}
      return;
    }
    if (Platform.isLinux) {
      try {
        await Process.run('notify-send', [title, body]);
      } catch (_) {}
    }
  }

  /// Vérifie immédiatement les favoris ; renvoie la liste des histoires ayant de nouveaux épisodes.
  static Future<List<Map<String, dynamic>>> checkNow() async {
    List<Map<String, dynamic>> found;
    if (_isAndroid) {
      final raw = await _channel.invokeMethod<List<dynamic>>('runCheckNow', {
        'dbPath': await DatabaseService.instance.dbPath,
      });
      found = (raw ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    } else {
      found = await _checkDart();
    }
    DatabaseService.changeNotifier.value++;
    return found;
  }

  static Future<List<Map<String, dynamic>>> _checkDart() async {
    final db = DatabaseService.instance;
    final favorites = await db.getFavorites();
    final client = HttpClient();
    final found = <Map<String, dynamic>>[];
    try {
      for (final s in favorites) {
        final slug = Uri.parse(s.url).pathSegments.lastOrNull;
        if (slug == null || slug.isEmpty) continue;
        try {
          final uri = Uri.parse('https://nartodrama.com/e/rs/detail/watch/$slug/check-new-episodes?lang=fr-FR');
          final req = await client.getUrl(uri);
          req.headers.set('Accept', 'application/json');
          req.headers.set('User-Agent', 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36');
          final res = await req.close().timeout(const Duration(seconds: 15));
          if (res.statusCode != HttpStatus.ok) {
            await res.drain();
            continue;
          }
          final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 15));
          final data = jsonDecode(body) as Map<String, dynamic>;
          final current = (data['current_count'] as num?)?.toInt() ?? (data['new_count'] as num?)?.toInt() ?? 0;
          final stored = s.episodeCount;
          if (current <= 0) continue;
          if (stored == null) {
            await db.updateEpisodeCount(s.url, current);
          } else if (current > stored) {
            await db.updateEpisodeCount(s.url, current, markNew: true);
            found.add({'url': s.url, 'title': s.title, 'count': current, 'added': current - stored});
          }
        } catch (_) {}
      }
    } finally {
      client.close();
    }
    return found;
  }
}
