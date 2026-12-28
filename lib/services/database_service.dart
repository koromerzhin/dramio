import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/episode.dart';
import '../models/story.dart';

class DatabaseService {
  DatabaseService._();
  static final DatabaseService instance = DatabaseService._();

  Database? _db;

  Future<Database> get db async {
    if (_db != null) return _db!;
    _db = await _open();
    await _migrateFromPrefs(_db!);
    return _db!;
  }

  Future<Database> _open() async {
    if (Platform.isLinux || Platform.isWindows) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final dir = await getApplicationDocumentsDirectory();
    final path = p.join(dir.path, 'showdrama.db');
    return openDatabase(
      path,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE stories (
            url TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            image_url TEXT,
            description TEXT,
            tags TEXT,
            episode_count INTEGER,
            is_favorite INTEGER NOT NULL DEFAULT 0,
            updated_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE episodes (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            story_url TEXT NOT NULL,
            number INTEGER NOT NULL,
            title TEXT,
            url TEXT NOT NULL,
            watched INTEGER NOT NULL DEFAULT 0,
            UNIQUE(story_url, number),
            FOREIGN KEY(story_url) REFERENCES stories(url) ON DELETE CASCADE
          )
        ''');
        await db.execute('''
          CREATE TABLE progress (
            story_url TEXT PRIMARY KEY,
            episode_number INTEGER NOT NULL,
            position_seconds INTEGER NOT NULL DEFAULT 0,
            updated_at INTEGER NOT NULL,
            FOREIGN KEY(story_url) REFERENCES stories(url) ON DELETE CASCADE
          )
        ''');
        await db.execute('''
          CREATE TABLE recents (
            story_url TEXT PRIMARY KEY,
            viewed_at INTEGER NOT NULL,
            FOREIGN KEY(story_url) REFERENCES stories(url) ON DELETE CASCADE
          )
        ''');
      },
    );
  }

  Future<void> _migrateFromPrefs(Database db) async {
    final prefs = await SharedPreferences.getInstance();
    final done = prefs.getBool('db_migrated_v1') ?? false;
    if (done) return;
    // favorites
    final favRaw = prefs.getStringList('favorite_stories') ?? const [];
    for (final s in favRaw) {
      try {
        final story = Story.fromJson(jsonDecode(s) as Map<String, dynamic>);
        await upsertStory(db, story, isFavorite: true);
      } catch (_) {}
    }
    // watched
    final watchedRaw = prefs.getStringList('watched_episodes') ?? const [];
    // watched stored as set of urls; map to episodes
    final watchedUrls = watchedRaw.toSet();
    // We don't have story mapping here; store later when episodes loaded.
    // Save watched urls in a temp prefs key for later? Instead, store in a table? Add watched_urls table? 
    // For simplicity, keep watched in episodes table only; migration of watched urls happens lazily.
    // progress
    final progressKeys = prefs.getKeys().where((k) => k.startsWith('progress_'));
    for (final k in progressKeys) {
      final url = k.substring('progress_'.length);
      final raw = prefs.getString(k);
      if (raw == null) continue;
      try {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        await db.insert('progress', {
          'story_url': url,
          'episode_number': (m['episode'] as num).toInt(),
          'position_seconds': (m['position'] as num?)?.toInt() ?? 0,
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        await _ensureStory(db, url);
      } catch (_) {}
    }
    // recents
    final recentsRaw = prefs.getStringList('recent_stories') ?? const [];
    for (final url in recentsRaw) {
      await _ensureStory(db, url);
      await db.insert('recents', {
        'story_url': url,
        'viewed_at': DateTime.now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    // episode cache
    final cacheKeys = prefs.getKeys().where((k) => k.startsWith('episodes_'));
    for (final k in cacheKeys) {
      final url = k.substring('episodes_'.length);
      final raw = prefs.getString(k);
      if (raw == null) continue;
      try {
        final list = jsonDecode(raw) as List;
        await _ensureStory(db, url);
        for (final e in list) {
          final ep = Episode(
            number: (e['n'] as num).toInt(),
            url: e['u'] as String,
          );
          await db.insert('episodes', {
            'story_url': url,
            'number': ep.number,
            'title': ep.title,
            'url': ep.url,
            'watched': watchedUrls.contains(ep.url) ? 1 : 0,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      } catch (_) {}
    }
    await prefs.setBool('db_migrated_v1', true);
  }

  Future<void> _ensureStory(Database db, String url) async {
    final existing = await db.query('stories', where: 'url = ?', whereArgs: [url], limit: 1);
    if (existing.isNotEmpty) return;
    await db.insert('stories', {
      'url': url,
      'title': url,
      'image_url': '',
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  // --- Stories ---
  Future<void> upsertStory(Database? dbParam, Story story, {bool isFavorite = false}) async {
    final database = dbParam ?? await db;
    await database.insert('stories', {
      'url': story.url,
      'title': story.title,
      'image_url': story.imageUrl,
      'description': story.description,
      'tags': jsonEncode(story.tags),
      'episode_count': story.episodeCount,
      'is_favorite': (isFavorite || story.isFavorite) ? 1 : (await _isFavorite(database, story.url) ? 1 : 0),
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<bool> _isFavorite(Database db, String url) async {
    final rows = await db.query('stories', columns: ['is_favorite'], where: 'url = ?', whereArgs: [url], limit: 1);
    if (rows.isEmpty) return false;
    return (rows.first['is_favorite'] as int? ?? 0) == 1;
  }

  Future<Story?> getStory(String url) async {
    final database = await db;
    final rows = await database.query('stories', where: 'url = ?', whereArgs: [url], limit: 1);
    if (rows.isEmpty) return null;
    return _rowToStory(rows.first);
  }

  Future<List<Story>> getFavorites() async {
    final database = await db;
    final rows = await database.query('stories', where: 'is_favorite = 1', orderBy: 'updated_at DESC');
    return rows.map(_rowToStory).toList();
  }

  Future<List<Story>> getStories() async {
    final database = await db;
    final rows = await database.query('stories', orderBy: 'updated_at DESC');
    return rows.map(_rowToStory).toList();
  }

  Future<List<Story>> getRecents() async {
    final database = await db;
    final rows = await database.rawQuery('''
      SELECT s.* FROM stories s
      JOIN recents r ON r.story_url = s.url
      ORDER BY r.viewed_at DESC
    ''');
    return rows.map(_rowToStory).toList();
  }

  Future<void> setFavorite(String url, bool value) async {
    final database = await db;
    await _ensureStory(database, url);
    await database.update('stories', {'is_favorite': value ? 1 : 0, 'updated_at': DateTime.now().millisecondsSinceEpoch}, where: 'url = ?', whereArgs: [url]);
  }

  Future<bool> isFavorite(String url) async {
    final database = await db;
    return _isFavorite(database, url);
  }

  Future<void> addRecent(String url) async {
    final database = await db;
    await _ensureStory(database, url);
    await database.insert('recents', {
      'story_url': url,
      'viewed_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Story _rowToStory(Map<String, Object?> r) => Story(
    title: r['title'] as String,
    imageUrl: (r['image_url'] as String?) ?? '',
    url: r['url'] as String,
    description: r['description'] as String?,
    tags: (r['tags'] == null) ? const [] : (jsonDecode(r['tags'] as String) as List).cast<String>(),
    episodeCount: (r['episode_count'] as num?)?.toInt(),
    isFavorite: (r['is_favorite'] as int? ?? 0) == 1,
  );

  // --- Episodes ---
  Future<void> saveEpisodes(String storyUrl, List<Episode> episodes) async {
    final database = await db;
    await _ensureStory(database, storyUrl);
    await database.delete('episodes', where: 'story_url = ?', whereArgs: [storyUrl]);
    final batch = database.batch();
    for (final e in episodes) {
      batch.insert('episodes', {
        'story_url': storyUrl,
        'number': e.number,
        'title': e.title,
        'url': e.url,
        'watched': 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  Future<void> saveEpisode(String storyUrl, Episode episode) async {
    final database = await db;
    await _ensureStory(database, storyUrl);
    final updated = await database.update(
      'episodes',
      {'title': episode.title, 'url': episode.url},
      where: 'story_url = ? AND number = ?',
      whereArgs: [storyUrl, episode.number],
    );
    if (updated == 0) {
      await database.insert('episodes', {
        'story_url': storyUrl,
        'number': episode.number,
        'title': episode.title,
        'url': episode.url,
        'watched': 0,
      });
    }
  }

  Future<List<Episode>> loadEpisodes(String storyUrl) async {
    final database = await db;
    final rows = await database.query('episodes', where: 'story_url = ?', whereArgs: [storyUrl], orderBy: 'number ASC');
    return rows.map((r) => Episode(
      number: r['number'] as int,
      url: r['url'] as String,
    )).toList();
  }

  Future<Set<String>> watchedUrls() async {
    final database = await db;
    final rows = await database.query('episodes', columns: ['url'], where: 'watched = 1');
    return rows.map((r) => r['url'] as String).toSet();
  }

  Future<void> markWatched(String episodeUrl) async {
    final database = await db;
    await database.update('episodes', {'watched': 1}, where: 'url = ?', whereArgs: [episodeUrl]);
  }

  Future<bool> isWatched(String episodeUrl) async {
    final database = await db;
    final rows = await database.query('episodes', columns: ['watched'], where: 'url = ?', whereArgs: [episodeUrl], limit: 1);
    if (rows.isEmpty) return false;
    return (rows.first['watched'] as int? ?? 0) == 1;
  }

  // --- Progress ---
  Future<void> saveProgress(String storyUrl, int episodeNumber, int positionSeconds) async {
    final database = await db;
    await _ensureStory(database, storyUrl);
    await database.insert('progress', {
      'story_url': storyUrl,
      'episode_number': episodeNumber,
      'position_seconds': positionSeconds,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Map<String, int>?> loadProgress(String storyUrl) async {
    final database = await db;
    final rows = await database.query('progress', where: 'story_url = ?', whereArgs: [storyUrl], limit: 1);
    if (rows.isEmpty) return null;
    return {
      'episode': rows.first['episode_number'] as int,
      'position': rows.first['position_seconds'] as int,
    };
  }
}
