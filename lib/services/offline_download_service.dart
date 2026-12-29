import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/episode.dart';
import 'database_service.dart';
import 'episode_cache_service.dart';
import 'nartodrama_service.dart';

class HlsItem {
  const HlsItem(this.kind, this.remoteUrl, this.localName);
  final String kind; // map, key, segment
  final String remoteUrl;
  final String localName;
}

String _extOf(String uri, String fallback) {
  final path = uri.split('?').first;
  final dot = path.lastIndexOf('.');
  if (dot < 0) return fallback;
  final ext = path.substring(dot + 1).toLowerCase();
  return RegExp(r'^[a-z0-9]{2,5}$').hasMatch(ext) ? ext : fallback;
}

/// Résout les URI relatifs à la base du flux HLS.
String resolveHlsUri(String baseUrl, String relative) =>
    Uri.parse(baseUrl).resolve(relative).toString();

/// Si la playlist est un master playlist, renvoie l'URL de la variante au plus haut débit.
String? hlsMasterVariantUrl(String text, String baseUrl) {
  if (!text.contains('#EXT-X-STREAM-INF')) return null;
  final lines = text.split('\n').map((l) => l.trim()).toList();
  String? best;
  var bestBw = -1;
  for (var i = 0; i < lines.length; i++) {
    if (!lines[i].startsWith('#EXT-X-STREAM-INF')) continue;
    final m = RegExp(r'BANDWIDTH=(\d+)').firstMatch(lines[i]);
    final bw = m != null ? int.tryParse(m.group(1)!) ?? 0 : 0;
    for (var j = i + 1; j < lines.length; j++) {
      final l = lines[j];
      if (l.isEmpty || l.startsWith('#')) continue;
      if (bw >= bestBw) {
        bestBw = bw;
        best = resolveHlsUri(baseUrl, l);
      }
      break;
    }
  }
  return best;
}

/// Liste ordonnée des fichiers à récupérer pour une playlist média HLS (clés, init, segments).
List<HlsItem> hlsItems(String text, String baseUrl) {
  final items = <HlsItem>[];
  var seg = 0;
  var key = 0;
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#EXT-X-MAP:')) {
      final m = RegExp(r'URI="([^"]+)"').firstMatch(line);
      if (m != null) {
        final uri = resolveHlsUri(baseUrl, m.group(1)!);
        items.add(HlsItem('map', uri, 'init_${key++}.${_extOf(uri, 'mp4')}'));
      }
    } else if (line.startsWith('#EXT-X-KEY:') &&
        line.contains('URI="') &&
        !line.contains('METHOD=NONE')) {
      final m = RegExp(r'URI="([^"]+)"').firstMatch(line);
      if (m != null) {
        final uri = resolveHlsUri(baseUrl, m.group(1)!);
        items.add(HlsItem('key', uri, 'key_${key++}.bin'));
      }
    } else if (!line.startsWith('#')) {
      items.add(
        HlsItem(
          'segment',
          resolveHlsUri(baseUrl, line),
          'seg_$seg.${_extOf(line, 'ts')}',
        ),
      );
      seg++;
    }
  }
  return items;
}

/// Réécrit une playlist média HLS pour ne pointer que vers des fichiers locaux.
String renderLocalHls(String text, List<HlsItem> items) {
  final mapQueue = items
      .where((i) => i.kind == 'map')
      .map((i) => i.localName)
      .toList();
  final keyQueue = items
      .where((i) => i.kind == 'key')
      .map((i) => i.localName)
      .toList();
  final segQueue = items
      .where((i) => i.kind == 'segment')
      .map((i) => i.localName)
      .toList();
  var mi = 0, ki = 0, si = 0;
  final result = <String>[];
  for (final raw in text.split('\n')) {
    final line = raw.trimRight();
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    if (trimmed.startsWith('#EXT-X-MAP:') && mi < mapQueue.length) {
      result.add(
        line.replaceFirst(RegExp(r'URI="[^"]*"'), 'URI="${mapQueue[mi++]}"'),
      );
    } else if (trimmed.startsWith('#EXT-X-KEY:') &&
        trimmed.contains('URI="') &&
        !trimmed.contains('METHOD=NONE') &&
        ki < keyQueue.length) {
      result.add(
        line.replaceFirst(RegExp(r'URI="[^"]*"'), 'URI="${keyQueue[ki++]}"'),
      );
    } else if (!trimmed.startsWith('#') && si < segQueue.length) {
      result.add(segQueue[si++]);
    } else {
      result.add(line);
    }
  }
  return '${result.join('\n')}\n';
}

class ActiveDownload {
  ActiveDownload({
    required this.id,
    required this.storyUrl,
    required this.number,
  });
  final String id;
  final String storyUrl;
  final int number;
  double progress = -1; // 0..1, -1 = indéterminé
  int bytesDone = 0;
  int bytesTotal = 0;

  String get key => '$storyUrl|$number';
}

class DownloadedEntry {
  const DownloadedEntry({
    required this.storyUrl,
    required this.number,
    required this.filePath,
    required this.sizeBytes,
    this.storyTitle,
  });
  final String storyUrl;
  final int number;
  final String filePath;
  final int sizeBytes;
  final String? storyTitle;
}

class OfflineDownloadService {
  OfflineDownloadService._() {
    _channel.setMethodCallHandler(_onNativeCall);
  }
  static final OfflineDownloadService instance = OfflineDownloadService._();
  static final ValueNotifier<int> changeNotifier = ValueNotifier<int>(0);

  static const _channel = MethodChannel('dramio/downloads');
  static const _ua =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  final Map<String, ActiveDownload> _active = {};
  final Map<String, bool> _cancelFlags = {};

  List<ActiveDownload> get activeTasks => _active.values.toList();

  ActiveDownload? activeFor(String storyUrl, int number) =>
      _active['$storyUrl|$number'];

  Future<dynamic> _onNativeCall(MethodCall call) async {
    if (call.method == 'progress') {
      final args = (call.arguments as Map).cast<dynamic, dynamic>();
      final id = args['id'] as String?;
      if (id == null) return null;
      for (final t in _active.values) {
        if (t.id == id) {
          final pct = (args['percent'] as num?)?.toInt() ?? -1;
          t.progress = pct < 0 ? -1 : pct / 100.0;
          t.bytesDone = (args['done'] as num?)?.toInt() ?? 0;
          t.bytesTotal = (args['total'] as num?)?.toInt() ?? 0;
          changeNotifier.value++;
          break;
        }
      }
    }
    return null;
  }

  Future<Directory> _rootDir() async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory(p.join(docs.path, 'downloads'));
  }

  String _dirHash(String storyUrl) {
    var h = 0x811c9dc5;
    for (final b in utf8.encode(storyUrl)) {
      h ^= b;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }

  Future<Directory> _episodeDir(String storyUrl, int number) async {
    final root = await _rootDir();
    return Directory(p.join(root.path, _dirHash(storyUrl), 'ep_$number'));
  }

  Future<String?> localFileFor(String storyUrl, int number) async {
    final database = await DatabaseService.instance.db;
    final rows = await database.query(
      'downloads',
      where: 'story_url = ? AND number = ?',
      whereArgs: [storyUrl, number],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final path = rows.first['file_path'] as String;
    if (!File(path).existsSync()) {
      await database.delete(
        'downloads',
        where: 'story_url = ? AND number = ?',
        whereArgs: [storyUrl, number],
      );
      return null;
    }
    return path;
  }

  /// Fichier sous-titre local associé à un épisode téléchargé, s'il existe.
  Future<String?> localSubtitleFileFor(String storyUrl, int number) async {
    final dir = await _episodeDir(storyUrl, number);
    for (final name in ['subtitle.srt', 'subtitle.vtt']) {
      final f = File(p.join(dir.path, name));
      if (f.existsSync()) {
        return f.path;
      }
    }
    return null;
  }

  Future<int> _downloadSubtitleIfAvailable(
    String storyUrl,
    int number,
    Directory dir,
  ) async {
    try {
      final cached = await DatabaseService.instance.loadEpisodes(storyUrl);
      String? subUrl;
      for (final e in cached) {
        if (e.number == number && normalizeSubtitleUrl(e.subtitleUrl) != null) {
          subUrl = e.subtitleUrl;
          break;
        }
      }
      if (subUrl == null) {
        return 0;
      }
      final body = await NartodramaService.httpGet(subUrl);
      if (body == null || body.trim().isEmpty) {
        return 0;
      }
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
      for (final name in ['subtitle.srt', 'subtitle.vtt']) {
        final f = File(p.join(dir.path, name));
        if (f.existsSync()) {
          await f.delete();
        }
      }
      final out = File(
        p.join(dir.path, 'subtitle.${subtitleFileExtension(subUrl)}'),
      );
      await out.writeAsString(body);
      return await out.length();
    } catch (_) {
      return 0;
    }
  }

  Future<Map<int, String>> downloadedForStory(String storyUrl) async {
    final database = await DatabaseService.instance.db;
    final rows = await database.query(
      'downloads',
      where: 'story_url = ?',
      whereArgs: [storyUrl],
    );
    final result = <int, String>{};
    for (final r in rows) {
      final path = r['file_path'] as String;
      if (File(path).existsSync()) {
        result[(r['number'] as num).toInt()] = path;
      }
    }
    return result;
  }

  Future<String> _resolveRemoteUrl(
    String storyUrl,
    int number,
    String? knownUrl,
  ) async {
    if (knownUrl != null && knownUrl.isNotEmpty) return knownUrl;
    final cached = await DatabaseService.instance.loadEpisodes(storyUrl);
    for (final e in cached) {
      if (e.number == number && e.url.isNotEmpty) return e.url;
    }
    final found = await NartodramaService.extract(
      storyUrl,
      episodeNumber: number,
    );
    if (found.isEmpty) {
      throw Exception('URL vidéo introuvable pour l’épisode $number.');
    }
    await EpisodeCacheService.saveOne(storyUrl, found.first);
    return found.first.url;
  }

  Future<String> download({
    required String storyUrl,
    required int number,
    String? remoteUrl,
  }) async {
    final key = '$storyUrl|$number';
    if (_active.containsKey(key)) {
      throw Exception('Téléchargement déjà en cours.');
    }
    final url = await _resolveRemoteUrl(storyUrl, number, remoteUrl);
    final dir = await _episodeDir(storyUrl, number);
    final id =
        '${DateTime.now().millisecondsSinceEpoch}_${math.Random().nextInt(99999)}';
    final task = ActiveDownload(id: id, storyUrl: storyUrl, number: number);
    _active[key] = task;
    changeNotifier.value++;
    try {
      Map<dynamic, dynamic> res;
      if (!kIsWeb && (Platform.isAndroid)) {
        res = (await _channel.invokeMethod<Map<dynamic, dynamic>>('download', {
          'id': id,
          'url': url,
          'dir': dir.path,
        }))!;
      } else {
        res = await _downloadDesktop(url, dir, task);
      }
      if (res['ok'] != true) {
        if (res['cancelled'] == true) throw Exception('Téléchargement annulé');
        throw Exception(res['error']?.toString() ?? 'Erreur de téléchargement');
      }
      final path = res['path'] as String;
      final subBytes = await _downloadSubtitleIfAvailable(
        storyUrl,
        number,
        dir,
      );
      final database = await DatabaseService.instance.db;
      await database.insert('downloads', {
        'story_url': storyUrl,
        'number': number,
        'file_path': path,
        'size_bytes': ((res['size'] as num?)?.toInt() ?? 0) + subBytes,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      changeNotifier.value++;
      return path;
    } finally {
      _active.remove(key);
      changeNotifier.value++;
    }
  }

  Future<void> cancel(String storyUrl, int number) async {
    final task = _active['$storyUrl|$number'];
    if (task == null) return;
    _cancelFlags[task.id] = true;
    if (Platform.isAndroid) {
      await _channel.invokeMethod('cancel', {'id': task.id});
    }
  }

  Future<Map<dynamic, dynamic>> _downloadDesktop(
    String url,
    Directory dir,
    ActiveDownload task,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    final cancelTimer = Timer.periodic(const Duration(milliseconds: 300), (_) {
      if (_cancelFlags[task.id] == true) client.close(force: true);
    });
    try {
      if (dir.existsSync()) await dir.delete(recursive: true);
      await dir.create(recursive: true);

      Future<Directory> fetchTo(
        String u,
        File dest, {
        bool report = true,
      }) async {
        final req = await client.getUrl(Uri.parse(u));
        req.headers.set(HttpHeaders.userAgentHeader, _ua);
        final resp = await req.close();
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          throw Exception('HTTP ${resp.statusCode}');
        }
        final total = resp.contentLength;
        var done = 0;
        final tmp = File('${dest.path}.part');
        final sink = tmp.openWrite();
        try {
          await for (final chunk in resp) {
            sink.add(chunk);
            done += chunk.length;
            if (report) {
              task.progress = total > 0 ? done / total : -1;
              task.bytesDone = done;
              task.bytesTotal = total;
              changeNotifier.value++;
            }
          }
        } finally {
          await sink.close();
        }
        if (dest.existsSync()) await dest.delete();
        await tmp.rename(dest.path);
        return dest.parent;
      }

      final probeReq = await client.getUrl(Uri.parse(url));
      probeReq.headers.set(HttpHeaders.userAgentHeader, _ua);
      final probeResp = await probeReq.close();
      if (probeResp.statusCode < 200 || probeResp.statusCode >= 300) {
        throw Exception('HTTP ${probeResp.statusCode}');
      }
      final bytes = <int>[];
      await for (final chunk in probeResp) {
        bytes.addAll(chunk);
        if (bytes.length >= 8192) break;
      }
      final contentType = (probeResp.headers.contentType?.value ?? '')
          .toLowerCase();
      final head = utf8.decode(bytes, allowMalformed: true);
      if (contentType.contains('mpegurl') ||
          head.trimLeft().startsWith('#EXTM3U')) {
        var playlistText = await NartodramaService.httpGetHtml(url) ?? '';
        if (!playlistText.trimLeft().startsWith('#EXTM3U')) {
          throw Exception('Playlist HLS illisible');
        }
        var baseUrl = url;
        final variant = hlsMasterVariantUrl(playlistText, baseUrl);
        if (variant != null) {
          baseUrl = variant;
          playlistText =
              await NartodramaService.httpGetHtml(variant) ?? playlistText;
        }
        final items = hlsItems(playlistText, baseUrl);
        final segs = items.where((i) => i.kind == 'segment').length;
        var doneSegs = 0;
        for (final it in items) {
          if (_cancelFlags[task.id] == true) {
            throw Exception('Téléchargement annulé');
          }
          await fetchTo(
            it.remoteUrl,
            File(p.join(dir.path, it.localName)),
            report: false,
          );
          if (it.kind == 'segment') {
            doneSegs++;
            task.progress = segs > 0 ? doneSegs / segs : -1;
            changeNotifier.value++;
          }
        }
        final playlistFile = File(p.join(dir.path, 'playlist.m3u8'));
        await playlistFile.writeAsString(renderLocalHls(playlistText, items));
        return {
          'ok': true,
          'path': playlistFile.path,
          'size': await _dirSize(dir),
        };
      }
      // Téléchargement direct complet (le probe a été relu pour éviter les flux tronqués).
      await fetchTo(
        url,
        File(p.join(dir.path, 'video.${_extOf(url, 'mp4')}')),
        report: true,
      );
      return {
        'ok': true,
        'path': '${dir.path}/video.${_extOf(url, 'mp4')}',
        'size': await _dirSize(dir),
      };
    } catch (e) {
      if (dir.existsSync()) await dir.delete(recursive: true);
      if (_cancelFlags[task.id] == true) {
        return {'ok': false, 'cancelled': true};
      }
      return {'ok': false, 'error': e.toString()};
    } finally {
      cancelTimer.cancel();
      _cancelFlags.remove(task.id);
      client.close(force: true);
    }
  }

  Future<int> _dirSize(Directory dir) async {
    var total = 0;
    if (!dir.existsSync()) return 0;
    await for (final e in dir.list(recursive: true)) {
      if (e is File) total += await e.length();
    }
    return total;
  }

  Future<void> delete(String storyUrl, int number) async {
    final database = await DatabaseService.instance.db;
    final rows = await database.query(
      'downloads',
      where: 'story_url = ? AND number = ?',
      whereArgs: [storyUrl, number],
      limit: 1,
    );
    if (rows.isNotEmpty) {
      final file = File(rows.first['file_path'] as String);
      final parent = file.parent;
      if (parent.path.contains('${p.separator}downloads${p.separator}') &&
          p.basename(parent.path).startsWith('ep_')) {
        if (parent.existsSync()) await parent.delete(recursive: true);
      } else if (file.existsSync()) {
        await file.delete();
      }
    }
    await database.delete(
      'downloads',
      where: 'story_url = ? AND number = ?',
      whereArgs: [storyUrl, number],
    );
    changeNotifier.value++;
  }

  Future<List<DownloadedEntry>> listAll() async {
    final database = await DatabaseService.instance.db;
    final rows = await database.rawQuery('''
      SELECT d.*, s.title AS story_title FROM downloads d
      LEFT JOIN stories s ON s.url = d.story_url
      ORDER BY d.created_at DESC
    ''');
    final result = <DownloadedEntry>[];
    for (final r in rows) {
      final path = r['file_path'] as String;
      if (!File(path).existsSync()) continue;
      result.add(
        DownloadedEntry(
          storyUrl: r['story_url'] as String,
          number: (r['number'] as num).toInt(),
          filePath: path,
          sizeBytes: (r['size_bytes'] as num?)?.toInt() ?? 0,
          storyTitle: r['story_title'] as String?,
        ),
      );
    }
    return result;
  }

  Future<int> totalSizeBytes() async {
    final all = await listAll();
    return all.fold<int>(0, (sum, e) => sum + e.sizeBytes);
  }

  Future<void> clearAll() async {
    final root = await _rootDir();
    if (root.existsSync()) await root.delete(recursive: true);
    final database = await DatabaseService.instance.db;
    await database.delete('downloads');
    changeNotifier.value++;
  }
}
