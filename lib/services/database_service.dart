import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/catalog.dart';
import '../models/episode.dart';
import '../models/story.dart';
import 'genre_mapper.dart';

class DatabaseService {
  DatabaseService._();
  static final DatabaseService instance = DatabaseService._();

  /// Incrémenté après un vidage complet pour que les vues rechargent leurs données.
  static final ValueNotifier<int> changeNotifier = ValueNotifier<int>(0);

  Database? _db;
  String? _dbPath;

  Future<String> get dbPath async {
    await db;
    return _dbPath!;
  }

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
    _dbPath = path;
    return openDatabase(
      path,
      version: 7,
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _createTaxonomyTables(db);
        }
        if (oldVersion < 3) {
          await db.execute(
            'ALTER TABLE stories ADD COLUMN detail_loaded INTEGER NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 4) {
          await db.execute(
            'ALTER TABLE stories ADD COLUMN has_new_episode INTEGER NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 5) {
          await _createDownloadsTable(db);
        }
        if (oldVersion < 6) {
          await db.execute('ALTER TABLE episodes ADD COLUMN subtitle_url TEXT');
        }
        if (oldVersion < 7) {
          await _migrateProgressV7(db);
        }
      },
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
            detail_loaded INTEGER NOT NULL DEFAULT 0,
            has_new_episode INTEGER NOT NULL DEFAULT 0,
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
            subtitle_url TEXT,
            watched INTEGER NOT NULL DEFAULT 0,
            UNIQUE(story_url, number),
            FOREIGN KEY(story_url) REFERENCES stories(url) ON DELETE CASCADE
          )
        ''');
        await db.execute('''
          CREATE TABLE progress (
            story_url TEXT NOT NULL,
            episode_number INTEGER NOT NULL,
            position_seconds INTEGER NOT NULL DEFAULT 0,
            updated_at INTEGER NOT NULL,
            PRIMARY KEY (story_url, episode_number),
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
        await _createTaxonomyTables(db);
        await _createDownloadsTable(db);
      },
    );
  }

  static Future<void> _createDownloadsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS downloads (
        story_url TEXT NOT NULL,
        number INTEGER NOT NULL,
        file_path TEXT NOT NULL,
        size_bytes INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL,
        PRIMARY KEY(story_url, number)
      )
    ''');
  }

  Future<void> _createTaxonomyTables(Database db) async {
    await db.execute('''
      CREATE TABLE taxonomy (
        kind TEXT NOT NULL,
        name TEXT NOT NULL,
        PRIMARY KEY(kind, name)
      )
    ''');
    await db.execute('''
      CREATE TABLE story_taxonomy (
        story_url TEXT NOT NULL,
        kind TEXT NOT NULL,
        name TEXT NOT NULL,
        PRIMARY KEY(story_url, kind, name),
        FOREIGN KEY(story_url) REFERENCES stories(url) ON DELETE CASCADE
      )
    ''');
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
    final progressKeys = prefs.getKeys().where(
      (k) => k.startsWith('progress_'),
    );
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
    final existing = await db.query(
      'stories',
      where: 'url = ?',
      whereArgs: [url],
      limit: 1,
    );
    if (existing.isNotEmpty) return;
    await db.insert('stories', {
      'url': url,
      'title': url,
      'image_url': '',
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> clearAll() async {
    final database = await db;
    await database.close();
    _db = null;
    final dir = await getApplicationDocumentsDirectory();
    await deleteDatabase(p.join(dir.path, 'showdrama.db'));
    final downloadsDir = Directory(p.join(dir.path, 'downloads'));
    if (downloadsDir.existsSync()) await downloadsDir.delete(recursive: true);
    changeNotifier.value++;
  }

  static const MethodChannel _nativeChannel = MethodChannel(
    'dramio/notifications',
  );

  Future<void> closeDb() async {
    await _db?.close();
    _db = null;
  }

  /// Exporte la base SQLite via l'explorateur de fichiers Android.
  /// Renvoie un statut : 'ok', 'cancelled', ou un message d'erreur.
  Future<String> exportBackup() async {
    try {
      final path = await dbPath;
      final res = await _nativeChannel.invokeMethod<Map<dynamic, dynamic>>(
        'exportDatabase',
        {'dbPath': path},
      );
      if (res != null && res['ok'] == true) return 'ok';
      return 'cancelled';
    } on PlatformException catch (e) {
      return e.message ?? 'Erreur sauvegarde';
    }
  }

  /// Restaure une base depuis un fichier choisi sur Android. Ferme puis rouvre la base.
  Future<String> importBackup() async {
    await closeDb();
    try {
      final path = await dbPath;
      final res = await _nativeChannel.invokeMethod<Map<dynamic, dynamic>>(
        'importDatabase',
        {'dbPath': path},
      );
      if (res != null && res['ok'] == true) {
        await db; // réouvre et vérifie la base
        changeNotifier.value++;
        return 'ok';
      }
      await db; // réouvre l'ancienne base si annulation
      return 'cancelled';
    } on PlatformException catch (e) {
      try {
        await db;
      } catch (_) {}
      return e.message ?? 'Fichier de sauvegarde invalide';
    }
  }

  // --- Stories ---
  Future<void> upsertStory(
    Database? dbParam,
    Story story, {
    bool isFavorite = false,
  }) async {
    final database = dbParam ?? await db;
    final rows = await database.query(
      'stories',
      where: 'url = ?',
      whereArgs: [story.url],
      limit: 1,
    );
    final old = rows.isNotEmpty ? rows.first : null;
    final previousFavorite = (old?['is_favorite'] as int? ?? 0) == 1;
    final previousDetail = (old?['detail_loaded'] as int? ?? 0) == 1;
    final previousNewEp = (old?['has_new_episode'] as int? ?? 0) == 1;

    // Ne jamais effacer des données déjà connues avec des valeurs vides (ex: refresh catalogue).
    final oldTags = (old?['tags'] == null)
        ? const <String>[]
        : (jsonDecode(old!['tags'] as String) as List).cast<String>();
    final effectiveTags = story.tags.isNotEmpty ? story.tags : oldTags;
    final oldDesc = old?['description'] as String?;
    final effectiveDesc =
        (story.description != null && story.description!.isNotEmpty)
        ? story.description
        : (oldDesc ?? story.description);
    final oldTitle = old?['title'] as String?;
    final oldImage = old?['image_url'] as String?;

    await database.insert('stories', {
      'url': story.url,
      'title': story.title.isNotEmpty ? story.title : (oldTitle ?? story.title),
      'image_url': story.imageUrl.isNotEmpty
          ? story.imageUrl
          : (oldImage ?? ''),
      'description': effectiveDesc,
      'tags': jsonEncode(effectiveTags),
      'episode_count': story.episodeCount ?? (old?['episode_count'] as int?),
      'is_favorite': (isFavorite || story.isFavorite || previousFavorite)
          ? 1
          : 0,
      'detail_loaded': previousDetail ? 1 : 0,
      'has_new_episode': (story.hasNewEpisode || previousNewEp) ? 1 : 0,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    if (effectiveTags.isNotEmpty) {
      await _linkTaxonomy(
        database,
        story.url,
        tags: effectiveTags,
        replace: false,
      );
    }
  }

  /// Importe un lot de cartes de catalogue en UNE transaction (préserve favoris,
  /// description, compte d'épisodes et tags déjà connus). Met à jour les genres liés.
  Future<int> upsertCatalogCards(List<CatalogCard> cards) async {
    if (cards.isEmpty) return 0;
    final database = await db;
    final existingRows = await database.query('stories');
    final existing = {for (final r in existingRows) r['url'] as String: r};
    final now = DateTime.now().millisecondsSinceEpoch;

    final mergedByUrl = <String, CatalogCard>{};
    for (final c in cards) {
      mergedByUrl[c.story.url] = mergedByUrl[c.story.url]?.merge(c) ?? c;
    }

    await database.transaction((txn) async {
      final batch = txn.batch();
      for (final entry in mergedByUrl.entries) {
        final url = entry.key;
        final c = entry.value;
        final s = c.story;
        final old = existing[url];
        final oldTags = (old?['tags'] == null)
            ? const <String>[]
            : (jsonDecode(old!['tags'] as String) as List).cast<String>();
        final tagSet = <String>{
          ...oldTags,
          ...c.tags.map((t) => t.replaceFirst('#', '').trim()),
        }..remove('');
        final tags = tagSet.toList();
        batch.insert('stories', {
          'url': url,
          'title': s.title.isNotEmpty ? s.title : (old?['title'] ?? ''),
          'image_url': s.imageUrl.isNotEmpty
              ? s.imageUrl
              : (old?['image_url'] ?? ''),
          'description': old?['description'],
          'tags': jsonEncode(tags),
          'episode_count': s.episodeCount ?? (old?['episode_count'] as int?),
          'is_favorite': old?['is_favorite'] ?? (s.isFavorite ? 1 : 0),
          'detail_loaded': old?['detail_loaded'] ?? 0,
          'has_new_episode': old?['has_new_episode'] ?? 0,
          'updated_at': old?['updated_at'] ?? now,
        }, conflictAlgorithm: ConflictAlgorithm.replace);

        for (final g in c.genres) {
          batch.insert('taxonomy', {
            'kind': 'genre',
            'name': g,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
          batch.insert('story_taxonomy', {
            'story_url': url,
            'kind': 'genre',
            'name': g,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
        for (final t in tags) {
          batch.insert('taxonomy', {
            'kind': 'tag',
            'name': t,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
          batch.insert('story_taxonomy', {
            'story_url': url,
            'kind': 'tag',
            'name': t,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }
      await batch.commit(noResult: true);
    });
    changeNotifier.value++;
    return mergedByUrl.length;
  }

  Future<Map<String, Set<String>>> getStoryGenresMap() async {
    final database = await db;
    final rows = await database.query(
      'story_taxonomy',
      columns: ['story_url', 'name'],
      where: 'kind = ?',
      whereArgs: ['genre'],
    );
    final out = <String, Set<String>>{};
    for (final r in rows) {
      out
          .putIfAbsent(r['story_url'] as String, () => <String>{})
          .add(r['name'] as String);
    }
    return out;
  }

  Future<List<String>> getLinkedGenres() async {
    final database = await db;
    final rows = await database.rawQuery(
      "SELECT DISTINCT name FROM story_taxonomy WHERE kind = 'genre' ORDER BY name COLLATE NOCASE ASC",
    );
    return rows.map((r) => r['name'] as String).toList();
  }

  // --- Tags, genres, fournisseurs ---
  List<String> _cleanNames(Iterable<String> names) => names
      .map((n) => n.trim().replaceFirst(RegExp(r'^#'), ''))
      .where((n) => n.isNotEmpty)
      .toSet()
      .toList();

  Future<List<String>> _namesOf(Database database, String kind) async {
    final rows = await database.query(
      'taxonomy',
      columns: ['name'],
      where: 'kind = ?',
      whereArgs: [kind],
      orderBy: 'name COLLATE NOCASE',
    );
    return rows.map((r) => r['name'] as String).toList();
  }

  Future<List<String>> getTaxonomy(String kind) async =>
      _namesOf(await db, kind);

  Future<Map<String, List<String>>> getStoryTaxonomy(String storyUrl) async {
    final database = await db;
    final rows = await database.query(
      'story_taxonomy',
      where: 'story_url = ?',
      whereArgs: [storyUrl],
    );
    final result = <String, List<String>>{};
    for (final r in rows) {
      result
          .putIfAbsent(r['kind'] as String, () => [])
          .add(r['name'] as String);
    }
    for (final list in result.values) {
      list.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    }
    return result;
  }

  Future<bool> isDetailLoaded(String url) async {
    final database = await db;
    final rows = await database.query(
      'stories',
      columns: ['detail_loaded'],
      where: 'url = ?',
      whereArgs: [url],
      limit: 1,
    );
    return rows.isNotEmpty && (rows.first['detail_loaded'] as int? ?? 0) == 1;
  }

  Future<void> markDetailLoaded(String url) async {
    final database = await db;
    await _ensureStory(database, url);
    await database.update(
      'stories',
      {'detail_loaded': 1},
      where: 'url = ?',
      whereArgs: [url],
    );
  }

  Future<void> saveTaxonomy(String kind, Iterable<String> names) async {
    final database = await db;
    for (final name in _cleanNames(names)) {
      await database.insert('taxonomy', {
        'kind': kind,
        'name': name,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  Future<void> linkStoryTaxonomy(
    String storyUrl, {
    Iterable<String>? tags,
    Iterable<String>? genres,
    Iterable<String>? providers,
    String? provider,
    bool replace = true,
  }) async {
    final database = await db;
    await _linkTaxonomy(
      database,
      storyUrl,
      tags: tags,
      genres: genres,
      providers: providers,
      provider: provider,
      replace: replace,
    );
  }

  Future<void> _linkTaxonomy(
    Database database,
    String storyUrl, {
    Iterable<String>? tags,
    Iterable<String>? genres,
    Iterable<String>? providers,
    String? provider,
    bool replace = true,
  }) async {
    await _ensureStory(database, storyUrl);
    final tagList = tags == null ? null : _cleanNames(tags);
    var genreList = genres == null ? null : _cleanNames(genres);
    var providerList = providers == null ? null : _cleanNames(providers);

    // Les tags d'une histoire correspondent souvent à un genre du site : on les lie.
    if (genreList == null || genreList.isEmpty) {
      final inferred = tagList != null
          ? GenreMapper.inferFromTags(tagList)
          : <String>[];
      final known = (await _namesOf(
        database,
        'genre',
      )).map((g) => GenreMapper.normalize(g)).toSet();
      final extra =
          tagList?.where((t) => known.contains(GenreMapper.normalize(t))) ??
          const <String>[];
      final combined = {...inferred, ...extra}.toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      if (genreList == null || combined.isNotEmpty) genreList = combined;
    }
    if (provider != null && provider.isNotEmpty) {
      final known = await _namesOf(database, 'provider');
      final match = known.firstWhere(
        (p) =>
            p.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '') ==
            provider.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), ''),
        orElse: () => provider,
      );
      providerList = {...?(providerList), match}.toList();
    }

    for (final entry in {
      'tag': tagList,
      'genre': genreList,
      'provider': providerList,
    }.entries) {
      if (entry.value == null) continue;
      if (replace && entry.value!.isNotEmpty) {
        await database.delete(
          'story_taxonomy',
          where: 'story_url = ? AND kind = ?',
          whereArgs: [storyUrl, entry.key],
        );
      }
      for (final name in entry.value!) {
        await database.insert('taxonomy', {
          'kind': entry.key,
          'name': name,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        await database.insert('story_taxonomy', {
          'story_url': storyUrl,
          'kind': entry.key,
          'name': name,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    }
  }

  /// Retourne une correspondance slug (`/detail/watch/<slug>`) -> URL existante en base.
  Future<Map<String, String>> getStoryUrlsBySlug() async {
    final database = await db;
    final rows = await database.query('stories', columns: ['url']);
    final out = <String, String>{};
    for (final r in rows) {
      final url = r['url'] as String;
      final m = RegExp(r'/detail/watch/([^/?]+)').firstMatch(url);
      if (m != null) out.putIfAbsent(m.group(1)!, () => url);
    }
    return out;
  }

  Future<bool> _isFavorite(Database db, String url) async {
    final rows = await db.query(
      'stories',
      columns: ['is_favorite'],
      where: 'url = ?',
      whereArgs: [url],
      limit: 1,
    );
    if (rows.isEmpty) return false;
    return (rows.first['is_favorite'] as int? ?? 0) == 1;
  }

  Future<Story?> getStory(String url) async {
    final database = await db;
    final rows = await database.query(
      'stories',
      where: 'url = ?',
      whereArgs: [url],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _rowToStory(rows.first);
  }

  Future<List<Story>> getFavorites() async {
    final database = await db;
    final rows = await database.query(
      'stories',
      where: 'is_favorite = 1',
      orderBy: 'updated_at DESC',
    );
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
    await database.update(
      'stories',
      {
        'is_favorite': value ? 1 : 0,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'url = ?',
      whereArgs: [url],
    );
  }

  Future<bool> isFavorite(String url) async {
    final database = await db;
    return _isFavorite(database, url);
  }

  Future<void> markEpisodesSeen(String url) async {
    final database = await db;
    await database.update(
      'stories',
      {'has_new_episode': 0},
      where: 'url = ?',
      whereArgs: [url],
    );
  }

  Future<void> updateEpisodeCount(
    String url,
    int count, {
    bool markNew = false,
  }) async {
    final database = await db;
    await database.update(
      'stories',
      {'episode_count': count, if (markNew) 'has_new_episode': 1},
      where: 'url = ?',
      whereArgs: [url],
    );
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
    tags: (r['tags'] == null)
        ? const []
        : (jsonDecode(r['tags'] as String) as List).cast<String>(),
    episodeCount: (r['episode_count'] as num?)?.toInt(),
    isFavorite: (r['is_favorite'] as int? ?? 0) == 1,
    hasNewEpisode: (r['has_new_episode'] as int? ?? 0) == 1,
  );

  // --- Episodes ---
  Future<void> saveEpisodes(String storyUrl, List<Episode> episodes) async {
    for (final e in episodes) {
      await saveEpisode(storyUrl, e);
    }
  }

  Future<void> saveEpisode(String storyUrl, Episode episode) async {
    final database = await db;
    await _ensureStory(database, storyUrl);
    final sub = normalizeSubtitleUrl(episode.subtitleUrl);
    final values = <String, Object?>{
      'title': episode.title,
      'url': episode.url,
      'subtitle_url': ?sub,
    };
    final updated = await database.update(
      'episodes',
      values,
      where: 'story_url = ? AND number = ?',
      whereArgs: [storyUrl, episode.number],
    );
    if (updated == 0) {
      await database.insert('episodes', {
        'story_url': storyUrl,
        'number': episode.number,
        ...values,
        'watched': 0,
      });
    }
  }

  Future<List<Episode>> loadEpisodes(String storyUrl) async {
    final database = await db;
    final rows = await database.query(
      'episodes',
      where: 'story_url = ?',
      whereArgs: [storyUrl],
      orderBy: 'number ASC',
    );
    return rows
        .map(
          (r) => Episode(
            number: r['number'] as int,
            url: r['url'] as String,
            customTitle: r['title'] as String?,
            subtitleUrl: r['subtitle_url'] as String?,
          ),
        )
        .toList();
  }

  Future<Set<String>> watchedUrls() async {
    final database = await db;
    final rows = await database.query(
      'episodes',
      columns: ['url'],
      where: 'watched = 1',
    );
    return rows.map((r) => r['url'] as String).toSet();
  }

  Future<void> markWatched(String episodeUrl) async {
    final database = await db;
    await database.update(
      'episodes',
      {'watched': 1},
      where: 'url = ?',
      whereArgs: [episodeUrl],
    );
  }

  Future<void> unmarkWatched(String episodeUrl) async {
    final database = await db;
    await database.update(
      'episodes',
      {'watched': 0},
      where: 'url = ?',
      whereArgs: [episodeUrl],
    );
  }

  Future<bool> isWatched(String episodeUrl) async {
    final database = await db;
    final rows = await database.query(
      'episodes',
      columns: ['watched'],
      where: 'url = ?',
      whereArgs: [episodeUrl],
      limit: 1,
    );
    if (rows.isEmpty) return false;
    return (rows.first['watched'] as int? ?? 0) == 1;
  }

  // --- Progress ---
  Future<void> saveProgress(
    String storyUrl,
    int episodeNumber,
    int positionSeconds,
  ) async {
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
    final rows = await database.query(
      'progress',
      where: 'story_url = ? AND position_seconds > 0',
      whereArgs: [storyUrl],
      orderBy: 'updated_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return {
      'episode': rows.first['episode_number'] as int,
      'position': rows.first['position_seconds'] as int,
    };
  }

  Future<int> loadEpisodeProgress(String storyUrl, int episodeNumber) async {
    final database = await db;
    final rows = await database.query(
      'progress',
      columns: ['position_seconds'],
      where: 'story_url = ? AND episode_number = ?',
      whereArgs: [storyUrl, episodeNumber],
      limit: 1,
    );
    if (rows.isEmpty) return 0;
    return rows.first['position_seconds'] as int;
  }

  Future<Map<int, int>> loadAllEpisodeProgress(String storyUrl) async {
    final database = await db;
    final rows = await database.query(
      'progress',
      columns: ['episode_number', 'position_seconds'],
      where: 'story_url = ? AND position_seconds > 0',
      whereArgs: [storyUrl],
    );
    return {
      for (final r in rows)
        r['episode_number'] as int: r['position_seconds'] as int,
    };
  }

  Future<void> _migrateProgressV7(Database db) async {
    await db.execute('ALTER TABLE progress RENAME TO progress_old_v7');
    await db.execute('''
      CREATE TABLE progress (
        story_url TEXT NOT NULL,
        episode_number INTEGER NOT NULL,
        position_seconds INTEGER NOT NULL DEFAULT 0,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (story_url, episode_number),
        FOREIGN KEY(story_url) REFERENCES stories(url) ON DELETE CASCADE
      )
    ''');
    await db.execute('''
      INSERT OR REPLACE INTO progress (story_url, episode_number, position_seconds, updated_at)
      SELECT story_url, episode_number, position_seconds, updated_at FROM progress_old_v7
    ''');
    await db.execute('DROP TABLE progress_old_v7');
  }
}
