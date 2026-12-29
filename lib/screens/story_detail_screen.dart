import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../models/catalog.dart';
import '../models/episode.dart';
import '../models/story.dart';
import '../services/database_service.dart';
import '../services/episode_cache_service.dart';
import '../services/favorites_service.dart';
import '../services/notification_service.dart';
import '../services/nartodrama_service.dart';
import '../services/offline_download_service.dart';
import '../services/progress_service.dart';
import '../services/share_link_service.dart';
import '../services/watched_service.dart';
import 'player_screen.dart';

class StoryDetailScreen extends StatefulWidget {
  const StoryDetailScreen({super.key, required this.story, this.onClose});

  final Story story;
  final VoidCallback? onClose;

  @override
  State<StoryDetailScreen> createState() => _StoryDetailScreenState();
}

class _StoryDetailScreenState extends State<StoryDetailScreen> {
  late Story _story;
  bool _loadingDetail = false;
  bool _loadingCount = false;
  bool _refreshingAll = false;
  bool _loadingEpisodes = false;
  bool _cancelled = false;
  int? _loadingEpisode;
  List<Episode> _episodes = const [];
  int _episodeDone = 0;
  int _episodeTotal = 0;
  bool _isFavorite = false;
  Set<String> _watched = const {};
  Map<String, int>? _progress;
  Map<String, List<String>> _taxonomy = const {};
  Map<int, String> _downloadedEps = const {};
  String? _error;
  int? _failedEpisode;

  @override
  void initState() {
    super.initState();
    _story = widget.story;
    DatabaseService.instance.markEpisodesSeen(_story.url);
    _loadTaxonomy();
    _loadFavorite();
    _loadWatched();
    _loadProgress();
    _loadCachedEpisodes();
    _loadDownloads();
    OfflineDownloadService.changeNotifier.addListener(_loadDownloads);
    _maybeLoadDetail();
    _indexGenresInBackground();
  }

  @override
  void dispose() {
    OfflineDownloadService.changeNotifier.removeListener(_loadDownloads);
    super.dispose();
  }

  Future<void> _loadDownloads() async {
    final map = await OfflineDownloadService.instance.downloadedForStory(
      _story.url,
    );
    if (mounted) setState(() => _downloadedEps = map);
  }

  Future<void> _downloadOffline(int number) async {
    final remote = _episodes.where((e) => e.number == number).firstOrNull?.url;
    try {
      await OfflineDownloadService.instance.download(
        storyUrl: _story.url,
        number: number,
        remoteUrl: remote,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Épisode $number disponible hors-ligne')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Épisode $number : $msg')));
    }
  }

  Future<void> _confirmDeleteDownload(int number) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer le téléchargement ?'),
        content: Text('L’épisode $number ne sera plus disponible hors-ligne.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await OfflineDownloadService.instance.delete(_story.url, number);
    }
  }

  Widget _buildOfflineAction(int number) {
    final active = OfflineDownloadService.instance.activeFor(
      _story.url,
      number,
    );
    if (active != null) {
      return Tooltip(
        message: 'Annuler le téléchargement',
        child: InkWell(
          onTap: () =>
              OfflineDownloadService.instance.cancel(_story.url, number),
          borderRadius: BorderRadius.circular(24),
          child: SizedBox(
            width: 40,
            height: 40,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CircularProgressIndicator(
                  value: active.progress >= 0 ? active.progress : null,
                  strokeWidth: 2.5,
                ),
                const Icon(Icons.close, size: 15),
              ],
            ),
          ),
        ),
      );
    }
    if (_downloadedEps.containsKey(number)) {
      return IconButton(
        icon: const Icon(Icons.offline_pin, color: Colors.green),
        tooltip: 'Disponible hors-ligne (appuyer pour supprimer)',
        onPressed: () => _confirmDeleteDownload(number),
      );
    }
    return IconButton(
      icon: const Icon(Icons.download_for_offline_outlined),
      tooltip: 'Télécharger pour hors-ligne',
      onPressed: () => _downloadOffline(number),
    );
  }

  Future<void> _indexGenresInBackground() async {
    final count = await NartodramaService.indexLocalGenres();
    if (!mounted) return;
    if (count > 0 && _story.episodeCount == null) {
      final fresh = await DatabaseService.instance.getStory(_story.url);
      if (fresh?.episodeCount != null && mounted) {
        setState(
          () => _story = _story.copyWith(episodeCount: fresh!.episodeCount),
        );
      }
    }
    _loadTaxonomy();
  }

  Future<void> _maybeLoadDetail() async {
    if (_story.episodeCount != null &&
        _story.description != null &&
        await DatabaseService.instance.isDetailLoaded(_story.url)) {
      return;
    }
    if (mounted) _loadDetail();
  }

  Future<void> _loadWatched() async {
    final set = await WatchedService.load();
    if (mounted) setState(() => _watched = set);
  }

  Map<int, int> _positions = {};

  Future<void> _loadProgress() async {
    final p = await ProgressService.load(_story.url);
    final all = await ProgressService.loadAll(_story.url);
    if (mounted) {
      setState(() {
        _progress = p;
        _positions = all;
      });
    }
  }

  Future<void> _loadCachedEpisodes() async {
    final cached = await EpisodeCacheService.load(_story.url);
    if (cached != null && cached.isNotEmpty && mounted) {
      setState(() => _episodes = cached);
    }
  }

  Future<void> _exportM3u({bool silent = false}) async {
    if (_episodes.isEmpty) {
      await _loadEpisodes();
    }
    if (_episodes.isEmpty) return;
    final dir = await getApplicationDocumentsDirectory();
    final safe = _story.title.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');
    final file = File('${dir.path}/$safe.m3u');
    final buf = StringBuffer('#EXTM3U\n');
    for (final ep in _episodes) {
      buf.writeln('#EXTINF:-1,${_story.title} - ${ep.title}');
      buf.writeln(ep.url);
    }
    await file.writeAsString(buf.toString());
    if (!silent && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('M3U créé : ${file.path}')));
    }
  }

  Future<void> _loadTaxonomy() async {
    final map = await DatabaseService.instance.getStoryTaxonomy(_story.url);
    if (mounted) setState(() => _taxonomy = map);
  }

  Future<void> _loadFavorite() async {
    final fav = await FavoritesService.isFavorite(_story.url);
    if (mounted) setState(() => _isFavorite = fav);
  }

  Future<void> _toggleFavorite() async {
    if (_isFavorite) {
      await FavoritesService.remove(_story.url);
      if (mounted) setState(() => _isFavorite = false);
    } else {
      setState(() => _isFavorite = true);
      await FavoritesService.add(_story);
      if (_episodes.isEmpty || _episodes.length < (_story.episodeCount ?? 0)) {
        await _loadEpisodes();
      }
      final stored = await DatabaseService.instance.loadEpisodes(_story.url);
      final n = stored.length > _episodes.length
          ? stored.length
          : _episodes.length;
      if (n > 0) {
        if (mounted && _episodes.isEmpty) setState(() => _episodes = stored);
        await _exportM3u(silent: true);
      }
      await NotificationService.show(
        title: n > 0 ? 'Favori prêt : ${_story.title}' : 'Favori ajouté',
        body: n > 0
            ? '$n épisodes récupérés.'
            : 'Impossible de récupérer les épisodes pour le moment.',
      );
    }
  }

  Future<void> _applyDetail(StoryDetail detail, {bool force = false}) async {
    final s = detail.story;
    final tagSet = <String>{..._story.tags, ...s.tags};
    final merged = _story.copyWith(
      // Toujours conserver l'URL d'origine (clé primaire en base et liens épisodes).
      url: _story.url,
      // '' = fetched but empty, avoids refetching stories with no description.
      description: force
          ? (s.description ?? _story.description ?? '')
          : (_story.description != null && _story.description!.isNotEmpty
                ? _story.description
                : (s.description ?? _story.description ?? '')),
      tags: tagSet.toList(),
      episodeCount: s.episodeCount ?? _story.episodeCount,
      imageUrl: (s.imageUrl.isNotEmpty && (_story.imageUrl.isEmpty || force))
          ? s.imageUrl
          : _story.imageUrl,
      title:
          (s.title.isNotEmpty &&
              (_story.title.isEmpty || _story.imageUrl.isEmpty || force))
          ? s.title
          : _story.title,
    );
    await DatabaseService.instance.saveTaxonomy('tag', detail.tags);
    await DatabaseService.instance.saveTaxonomy('genre', detail.genres);
    await DatabaseService.instance.saveTaxonomy('provider', detail.providers);
    await DatabaseService.instance.upsertStory(null, merged);
    await DatabaseService.instance.linkStoryTaxonomy(
      merged.url,
      tags: merged.tags.isEmpty ? null : merged.tags,
      genres: detail.storyGenres.isEmpty ? null : detail.storyGenres,
      provider: detail.provider,
      replace: false,
    );
    await DatabaseService.instance.markDetailLoaded(merged.url);
    if (!mounted) {
      return;
    }
    setState(() => _story = merged);
    _loadTaxonomy();
  }

  Future<void> _loadDetail() async {
    setState(() => _loadingDetail = true);
    try {
      await _applyDetail(await NartodramaService.fetchStoryDetail(_story.url));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loadingDetail = false);
    }
  }

  Future<void> _refreshAll() async {
    if (_refreshingAll) return;
    setState(() {
      _refreshingAll = true;
      _loadingDetail = true;
      _error = null;
    });
    try {
      final detail = await NartodramaService.fetchStoryDetail(_story.url);
      await _applyDetail(detail, force: true);
      await _loadCachedEpisodes();
      await _loadFavorite();
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Données mises à jour — ${_story.episodeCount ?? '?'} épisodes',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) {
        setState(() {
          _refreshingAll = false;
          _loadingDetail = false;
        });
      }
    }
  }

  Future<void> _refreshEpisodeCount() async {
    setState(() {
      _loadingCount = true;
      _error = null;
    });
    try {
      final detail = await NartodramaService.fetchStoryDetail(_story.url);
      if (!mounted) {
        return;
      }
      if (detail.story.episodeCount == null) {
        setState(() => _error = 'Nombre d’épisodes indisponible');
        return;
      }
      await _applyDetail(detail);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loadingCount = false);
    }
  }

  String _episodePageUrl(int number) {
    final uri = Uri.parse(_story.url);
    final slug = uri.pathSegments.last;
    final lang = uri.queryParameters['lang'] ?? 'fr-FR';
    return '${uri.origin}/detail/watch/$slug/$number?lang=${Uri.encodeComponent(lang)}';
  }

  Future<void> _openEpisodeOnSite(int number) async {
    final url = _episodePageUrl(number);
    if (Platform.isLinux || Platform.isWindows || Platform.isMacOS) {
      await Process.start('xdg-open', [url]);
    } else {
      await InAppBrowser().openUrlRequest(
        urlRequest: URLRequest(url: WebUri(url)),
      );
    }
  }

  bool get _isStoryDubbed =>
      isDubbedText(_story.title) ||
      _story.url.toLowerCase().contains('doublage');

  Future<void> _onEpisodePressed(int number) async {
    final pos = _positions[number] ?? 0;
    if (pos < 10) {
      await _resumePlayback(number);
      return;
    }
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Épisode $number',
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text('Tu t’es arrêté à ${_formatPosition(pos)}.'),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, 'resume'),
                icon: const Icon(Icons.play_arrow),
                label: Text('Reprendre à ${_formatPosition(pos)}'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(ctx, 'restart'),
                icon: const Icon(Icons.replay),
                label: const Text('Revoir depuis le début'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'restart') {
      await ProgressService.save(_story.url, number, 0);
      final ep = _episodes.where((e) => e.number == number).firstOrNull;
      if (ep != null && ep.url.isNotEmpty) {
        await WatchedService.unmarkWatched(ep.url);
        if (mounted) {
          setState(() => _watched = {..._watched}..remove(ep.url));
        }
      }
      if (mounted) {
        setState(() => _positions = {..._positions}..remove(number));
      }
    }
    if (!mounted) return;
    await _resumePlayback(number);
  }

  Future<void> _openPlayer(Episode ep) async {
    final navigator = Navigator.of(context);
    await navigator.push(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          episode: ep,
          playlist: _episodes,
          seriesUrl: _story.url,
          episodeCount: _story.episodeCount,
          isDubbed: _isStoryDubbed,
        ),
      ),
    );
    if (mounted) {
      _loadWatched();
      _loadProgress();
      _loadCachedEpisodes();
    }
  }

  Future<void> _resumePlayback(int number) async {
    var ep = _episodes.where((e) => e.number == number).firstOrNull;
    if (ep == null && _downloadedEps.containsKey(number)) {
      await _openPlayer(Episode(number: number, url: ''));
      return;
    }
    if (ep == null) {
      await _loadSingleEpisode(number);
      if (!mounted) return;
      ep = _episodes.where((e) => e.number == number).firstOrNull;
    }
    if (ep != null) {
      await _openPlayer(ep);
    } else if (mounted) {
      setState(
        () =>
            _error = 'Épisode $number temporairement indisponible sur le site.',
      );
    }
  }

  String _formatPosition(int seconds) {
    final m = seconds ~/ 60;
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _loadSingleEpisode(int number) async {
    setState(() {
      _loadingEpisode = number;
      _error = null;
      _failedEpisode = null;
    });
    try {
      final found = await NartodramaService.extract(
        _story.url,
        episodeNumber: number,
      );
      if (!mounted) {
        return;
      }
      if (found.isEmpty) {
        setState(() {
          _error = 'Épisode $number temporairement indisponible sur le site.';
          _failedEpisode = number;
        });
        return;
      }
      await EpisodeCacheService.saveOne(_story.url, found.first);
      if (!mounted) {
        return;
      }
      setState(() {
        _episodes = [
          ..._episodes.where((e) => e.number != found.first.number),
          ...found,
        ]..sort((a, b) => a.number.compareTo(b.number));
      });
      if (_isFavorite) await _exportM3u(silent: true);
    } catch (e) {
      if (mounted) {
        final msg = e.toString();
        final friendly =
            msg.contains('stream_temporarily_unavailable') ||
                msg.contains('timeout') ||
                msg.contains('Timeout') ||
                msg.contains('délai')
            ? 'Épisode $number : le site n’a pas pu fournir le flux vidéo pour le moment. Réessayez plus tard ou ouvrez l’épisode sur le site.'
            : msg.replaceFirst('Exception: ', '');
        setState(() {
          _error = friendly;
          _failedEpisode = number;
        });
      }
    } finally {
      if (mounted) setState(() => _loadingEpisode = null);
    }
  }

  Future<void> _loadEpisodes() async {
    if (_episodes.isNotEmpty &&
        _episodes.length >= (_story.episodeCount ?? 0)) {
      if (_isFavorite) await _exportM3u(silent: true);
      return;
    }
    setState(() {
      _loadingEpisodes = true;
      _cancelled = false;
      _error = null;
    });
    try {
      final episodes = await NartodramaService.extract(
        _story.url,
        onProgress: (done, total) {
          if (mounted) {
            setState(() {
              _episodeDone = done;
              _episodeTotal = total;
            });
          }
        },
        onEpisode: (ep) {
          EpisodeCacheService.saveOne(_story.url, ep);
          if (mounted) {
            setState(() {
              _episodes = [..._episodes.where((e) => e.number != ep.number), ep]
                ..sort((a, b) => a.number.compareTo(b.number));
            });
          }
        },
      );
      if (!mounted || _cancelled) return;
      final merged = {
        for (final e in _episodes) e.number: e,
        for (final e in episodes) e.number: e,
      }.values.toList()..sort((a, b) => a.number.compareTo(b.number));
      setState(() => _episodes = merged);
      await EpisodeCacheService.save(_story.url, episodes);
      _loadWatched();
      if (await FavoritesService.isFavorite(_story.url)) {
        await FavoritesService.add(
          _story.copyWith(episodeCount: _story.episodeCount ?? episodes.length),
        );
      }
      if (_isFavorite) await _exportM3u(silent: true);
    } catch (e) {
      if (mounted && !_cancelled) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loadingEpisodes = false);
    }
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    final v = details.primaryVelocity ?? 0;
    if (v > 300) {
      if (widget.onClose != null) {
        widget.onClose!();
      } else {
        Navigator.of(context).maybePop();
      }
    }
  }

  Future<void> _showShareSheet() async {
    final appLink = buildStoryQrLink(_story.url);
    final webLink = canonicalStoryUrl(_story.url);
    final messenger = ScaffoldMessenger.of(context);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Partager « ${_story.title} »',
                style: Theme.of(ctx).textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Center(
                child: Container(
                  color: Colors.white,
                  child: QrImageView(data: appLink, size: 190),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'L’autre personne scanne ce QR avec son téléphone : l’histoire s’ouvre dans Dramio. Elle peut aussi ouvrir le lien reçu.',
                textAlign: TextAlign.center,
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                icon: const Icon(Icons.send),
                label: const Text('Envoyer à un ami (lien Dramio)'),
                onPressed: () async {
                  final shared = await ShareLinkService.instance.shareText(
                    'Découvre « ${_story.title} » sur Dramio : $appLink',
                    'Partager ${_story.title}',
                  );
                  if (!shared) {
                    messenger.showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Lien Dramio copié dans le presse-papiers',
                        ),
                      ),
                    );
                  }
                },
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.public),
                label: const Text('Envoyer l’adresse web (navigateur)'),
                onPressed: () async {
                  final shared = await ShareLinkService.instance.shareText(
                    'Découvre « ${_story.title} » : $webLink',
                    'Partager ${_story.title}',
                  );
                  if (!shared) {
                    messenger.showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Adresse web copiée dans le presse-papiers',
                        ),
                      ),
                    );
                  }
                },
              ),
              const SizedBox(height: 4),
              TextButton.icon(
                icon: const Icon(Icons.copy),
                label: const Text('Copier le lien Dramio'),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: appLink));
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                  }
                  messenger.showSnackBar(
                    const SnackBar(content: Text('Lien Dramio copié')),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final episodeCount = _story.episodeCount ?? _episodes.length;
    return GestureDetector(
      onHorizontalDragEnd: _onHorizontalDragEnd,
      child: Scaffold(
        appBar: AppBar(
          leading: widget.onClose != null
              ? IconButton(
                  icon: const Icon(Icons.arrow_back),
                  onPressed: widget.onClose,
                )
              : null,
          title: Text(_story.title),
          actions: [
            IconButton(
              icon: const Icon(Icons.share),
              tooltip: 'Partager cette histoire',
              onPressed: _showShareSheet,
            ),
            IconButton(
              icon: _refreshingAll
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
              tooltip: 'Mettre à jour les données et les épisodes',
              onPressed: _refreshingAll ? null : _refreshAll,
            ),
            IconButton(
              icon: Icon(_isFavorite ? Icons.star : Icons.star_border),
              tooltip: _isFavorite
                  ? 'Retirer des favoris'
                  : 'Ajouter aux favoris',
              onPressed: _toggleFavorite,
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: _refreshAll,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.network(
                      _story.imageUrl,
                      height: 240,
                      fit: BoxFit.cover,
                      errorBuilder: (c, e, st) => const SizedBox(
                        height: 240,
                        child: Icon(Icons.broken_image_outlined, size: 48),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  _story.title,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (!_loadingDetail &&
                    (_taxonomy['tag']?.isEmpty ?? true) &&
                    (_taxonomy['genre']?.isEmpty ?? true))
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Tags et genres non renseignés sur le site',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.outline,
                      ),
                    ),
                  ),
                for (final entry in {
                  'tag': 'Tags',
                  'genre': 'Genres',
                  'provider': 'Fournisseur',
                }.entries)
                  if (_taxonomy[entry.key]?.isNotEmpty ?? false) ...[
                    const SizedBox(height: 8),
                    Text(
                      entry.value,
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final name in _taxonomy[entry.key]!)
                          Chip(
                            label: Text(entry.key == 'tag' ? '#$name' : name),
                          ),
                      ],
                    ),
                  ],
                const SizedBox(height: 12),
                if (_loadingDetail)
                  const Center(child: CircularProgressIndicator())
                else if (_story.description != null &&
                    _story.description!.isNotEmpty)
                  Text(_story.description!),
                if (_progress != null && (_progress!['episode'] ?? 0) > 0) ...[
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _loadingEpisode != null
                        ? null
                        : () => _resumePlayback(_progress!['episode']!),
                    icon: const Icon(Icons.play_arrow),
                    label: Text(
                      'Reprendre l’épisode ${_progress!['episode']}'
                      '${(_progress!['position'] ?? 0) > 0 ? ' (${_formatPosition(_progress!['position']!)})' : ''}',
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text(
                      _story.episodeCount != null
                          ? '${_story.episodeCount} épisodes'
                          : 'Nombre d’épisodes inconnu',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const Spacer(),
                    if (_loadingCount)
                      const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      IconButton(
                        icon: const Icon(Icons.refresh, size: 20),
                        tooltip: 'Mettre à jour le nombre d’épisodes',
                        onPressed: _refreshEpisodeCount,
                      ),
                  ],
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!, style: const TextStyle(color: Colors.red)),
                  if (_failedEpisode != null) ...[
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => _openEpisodeOnSite(_failedEpisode!),
                        icon: const Icon(Icons.open_in_browser, size: 18),
                        label: Text(
                          'Ouvrir l’épisode $_failedEpisode sur le site',
                        ),
                      ),
                    ),
                  ],
                ],
                const SizedBox(height: 24),
                if (_loadingEpisodes) ...[
                  if (_episodeTotal > 0)
                    LinearProgressIndicator(value: _episodeDone / _episodeTotal)
                  else
                    const LinearProgressIndicator(),
                  const SizedBox(height: 4),
                  Text(
                    _episodeTotal > 0
                        ? '$_episodeDone / $_episodeTotal (${(_episodeDone * 100 ~/ _episodeTotal)}%)'
                        : 'Récupération…',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                ],
                if (episodeCount == 0 && !_loadingEpisodes)
                  FilledButton.icon(
                    onPressed: _loadEpisodes,
                    icon: const Icon(Icons.download),
                    label: const Text('Charger les épisodes'),
                  ),
                if (episodeCount > 0) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'Épisodes',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      Wrap(
                        children: [
                          if (_episodes.isNotEmpty)
                            TextButton.icon(
                              onPressed: () => _exportM3u(),
                              icon: const Icon(Icons.playlist_play, size: 18),
                              label: const Text('M3U'),
                            ),
                          if (_loadingEpisodes)
                            TextButton.icon(
                              onPressed: () {
                                _cancelled = true;
                                NartodramaService.cancelExtract();
                              },
                              icon: const Icon(Icons.stop, size: 18),
                              label: const Text('Stopper'),
                            )
                          else if (_episodes.length < episodeCount)
                            TextButton.icon(
                              onPressed: _loadingEpisode != null
                                  ? null
                                  : _loadEpisodes,
                              icon: const Icon(Icons.download, size: 18),
                              label: const Text('Tout charger'),
                            ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: episodeCount,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (ctx, i) {
                      final number = i + 1;
                      final ep = _episodes
                          .where((e) => e.number == number)
                          .firstOrNull;
                      final isDownloaded = _downloadedEps.containsKey(number);
                      final watched = ep != null && _watched.contains(ep.url);
                      return ListTile(
                        leading: watched
                            ? const CircleAvatar(
                                backgroundColor: Colors.green,
                                child: Icon(Icons.check, color: Colors.white),
                              )
                            : CircleAvatar(child: Text('$number')),
                        title: Row(
                          children: [
                            Flexible(
                              child: Text(
                                ep?.title ?? 'Épisode $number',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: watched ? Colors.grey : null,
                                  decoration: watched
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                            ),
                            if ((ep?.isDubbed ?? false) || _isStoryDubbed)
                              Tooltip(
                                message: 'Traduction vocale (doublage)',
                                child: const Padding(
                                  padding: EdgeInsets.only(left: 6),
                                  child: Icon(
                                    Icons.record_voice_over,
                                    size: 18,
                                    color: Colors.teal,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        subtitle:
                            (isDownloaded || (_positions[number] ?? 0) >= 10)
                            ? Text(
                                [
                                  if (isDownloaded) 'Téléchargé',
                                  if ((_positions[number] ?? 0) >= 10)
                                    'Reprendre à ${_formatPosition(_positions[number]!)}',
                                ].join(' · '),
                                style: const TextStyle(fontSize: 12),
                              )
                            : null,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _buildOfflineAction(number),
                            if (_loadingEpisode == number &&
                                !_downloadedEps.containsKey(number))
                              const SizedBox(
                                width: 32,
                                height: 32,
                                child: Padding(
                                  padding: EdgeInsets.all(8),
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              )
                            else
                              IconButton(
                                icon: const Icon(Icons.play_arrow),
                                tooltip: 'Regarder',
                                onPressed: () => _onEpisodePressed(number),
                              ),
                          ],
                        ),
                        onTap: () => _onEpisodePressed(number),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
