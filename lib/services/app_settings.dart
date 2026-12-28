import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Reglages utilisateur persistes dans SharedPreferences avec notificateurs.
class AppSettings {
  AppSettings._();
  static final AppSettings instance = AppSettings._();

  final siteLang = ValueNotifier<String>('fr-FR');
  final catalogPageSize = ValueNotifier<int>(24);
  final catalogSort = ValueNotifier<String>('alpha');
  final checkMinutes = ValueNotifier<int>(60);
  final preferredQuality = ValueNotifier<String>('auto');
  final subtitleMode = ValueNotifier<String>('auto');

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    siteLang.value = p.getString('site_lang') ?? 'fr-FR';
    catalogPageSize.value = p.getInt('catalog_page_size') ?? 24;
    catalogSort.value = p.getString('catalog_sort') ?? 'alpha';
    checkMinutes.value = p.getInt('notif_check_minutes') ?? 60;
    preferredQuality.value = p.getString('pref_quality') ?? 'auto';
    subtitleMode.value = p.getString('subtitle_mode') ?? 'auto';
  }

  Future<void> setSiteLang(String v) async {
    siteLang.value = v;
    await (await SharedPreferences.getInstance()).setString('site_lang', v);
  }

  Future<void> setCatalogPageSize(int v) async {
    catalogPageSize.value = v;
    await (await SharedPreferences.getInstance()).setInt('catalog_page_size', v);
  }

  Future<void> setCatalogSort(String v) async {
    catalogSort.value = v;
    await (await SharedPreferences.getInstance()).setString('catalog_sort', v);
  }

  Future<void> setCheckMinutes(int v) async {
    checkMinutes.value = v;
    await (await SharedPreferences.getInstance()).setInt('notif_check_minutes', v);
  }

  Future<void> setPreferredQuality(String v) async {
    preferredQuality.value = v;
    await (await SharedPreferences.getInstance()).setString('pref_quality', v);
  }

  Future<void> setSubtitleMode(String v) async {
    subtitleMode.value = v;
    await (await SharedPreferences.getInstance()).setString('subtitle_mode', v);
  }

  static const MethodChannel _channel = MethodChannel('dramio/notifications');

  static Future<Map<String, String>> getAppInfo() async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final m = await _channel.invokeMethod<Map<dynamic, dynamic>>('getAppInfo');
        if (m != null) {
          return {
            'versionName': (m['versionName'] ?? '1.0.0').toString(),
            'versionCode': (m['versionCode'] ?? '').toString(),
          };
        }
      } catch (_) {}
    }
    return {'versionName': '1.0.0', 'versionCode': ''};
  }
}
