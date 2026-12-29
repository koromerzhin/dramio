import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb, debugPrint;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'nartodrama_service.dart';

/// Compare deux versions sémantiques (ignore le préfixe `v` et le suffixe `+build`).
/// Retourne <0 si [a] < [b], 0 si égales, >0 si [a] > [b].
int compareVersions(String a, String b) {
  List<int> parts(String s) {
    final clean = s
        .trim()
        .replaceFirst(RegExp(r'^v', caseSensitive: false), '')
        .split('+')
        .first
        .split('-')
        .first;
    final list = clean.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    while (list.length < 3) {
      list.add(0);
    }
    return list.take(3).toList();
  }

  final pa = parts(a);
  final pb = parts(b);
  for (var i = 0; i < 3; i++) {
    if (pa[i] != pb[i]) return pa[i].compareTo(pb[i]);
  }
  return 0;
}

bool isNewerVersion(String current, String latest) =>
    compareVersions(latest, current) > 0;

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.tagName,
    required this.releaseUrl,
  });

  final String currentVersion;
  final String latestVersion;
  final String tagName;
  final String releaseUrl;

  bool get isNewer => isNewerVersion(currentVersion, latestVersion);
}

class UpdateService {
  UpdateService._();
  static final UpdateService instance = UpdateService._();

  static const String latestReleaseApi =
      'https://api.github.com/repos/koromerzhin/dramio/releases/latest';
  static const MethodChannel _channel = MethodChannel('dramio/notifications');
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();
  static final GlobalKey<ScaffoldMessengerState> messengerKey =
      GlobalKey<ScaffoldMessengerState>();

  DateTime? _lastCheckAt;
  Future<void>? _inFlight;

  /// Non null uniquement quand une version plus récente a été trouvée (bannière UI).
  final ValueNotifier<AppUpdateInfo?> availableUpdate =
      ValueNotifier<AppUpdateInfo?>(null);

  Future<String> currentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.isNotEmpty) return info.version;
    } catch (_) {}
    return '1.0.0';
  }

  Future<AppUpdateInfo> checkForUpdate() {
    final running = _inFlight;
    if (running != null) {
      return running
          .then((_) => _lastInfo!)
          .timeout(const Duration(seconds: 30));
    }
    final future = _runCheck();
    _inFlight = future.then<void>((_) {}, onError: (_) {}).whenComplete(() {
      _inFlight = null;
    });
    return future;
  }

  AppUpdateInfo? _lastInfo;

  Future<AppUpdateInfo> _runCheck() async {
    final current = await currentVersion();
    final body = await NartodramaService.httpGet(latestReleaseApi, ajax: true);
    if (body == null || body.isEmpty) {
      throw Exception(
        'Impossible de contacter GitHub (vérifie la connexion ou réessaie plus tard).',
      );
    }
    Map<String, dynamic> json;
    try {
      json = jsonDecode(body) as Map<String, dynamic>;
    } catch (_) {
      throw Exception('Réponse GitHub illisible.');
    }
    final tag = (json['tag_name'] as String?)?.trim() ?? '';
    final htmlUrl = (json['html_url'] as String?)?.trim() ?? '';
    if (tag.isEmpty || htmlUrl.isEmpty) {
      throw Exception('Aucune release publiée trouvée sur GitHub.');
    }
    final cleanLatest = tag.replaceFirst(
      RegExp(r'^v', caseSensitive: false),
      '',
    );
    final info = AppUpdateInfo(
      currentVersion: current,
      latestVersion: cleanLatest,
      tagName: tag,
      releaseUrl: htmlUrl,
    );
    _lastCheckAt = DateTime.now();
    _lastInfo = info;
    availableUpdate.value = info.isNewer ? info : null;
    return info;
  }

  /// Vérification au démarrage (et au retour d'arrière-plan) avec retour visible.
  Future<void> checkInBackground({bool force = false}) async {
    final last = _lastCheckAt;
    if (!force &&
        (last == null ||
            DateTime.now().difference(last) < const Duration(minutes: 30))) {
      return;
    }
    try {
      final info = await checkForUpdate();
      if (!info.isNewer) {
        messengerKey.currentState?.showSnackBar(
          SnackBar(
            content: Text(
              'Vérification GitHub : Dramio est à jour (v${info.currentVersion})',
            ),
            duration: const Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else {
        _showUpdateDialog(info);
      }
    } catch (e) {
      debugPrint('startup update check failed: $e');
    }
  }

  void _showUpdateDialog(AppUpdateInfo info) {
    final overlayContext = navigatorKey.currentState?.overlay?.context;
    if (overlayContext == null || !overlayContext.mounted) return;
    showDialog<void>(
      context: overlayContext,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.system_update),
        title: Text('Nouvelle version ${info.tagName} disponible'),
        content: Text(
          'Version installée : ${info.currentVersion}.\n'
          'Une nouvelle version est disponible sur GitHub.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Plus tard'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              openReleaseUrl(info.releaseUrl);
            },
            child: const Text('Ouvrir GitHub'),
          ),
        ],
      ),
    );
  }

  void clearBanner() {
    availableUpdate.value = null;
  }

  Future<void> openReleaseUrl(String url) async {
    if (!kIsWeb && Platform.isAndroid) {
      await _channel.invokeMethod<void>('openUrl', {'url': url});
      return;
    }
    if (!kIsWeb && Platform.isLinux) {
      await Process.start('xdg-open', [url], mode: ProcessStartMode.detached);
    }
  }
}
