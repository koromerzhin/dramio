import 'package:material_ui/material_ui.dart';

import '../models/episode.dart';
import '../models/story.dart';
import '../services/favorites_service.dart';
import '../services/nartodrama_service.dart';
import '../services/watched_service.dart';
import 'player_screen.dart';

class StoryDetailScreen extends StatefulWidget {
  const StoryDetailScreen({super.key, required this.story});

  final Story story;

  @override
  State<StoryDetailScreen> createState() => _StoryDetailScreenState();
}

class _StoryDetailScreenState extends State<StoryDetailScreen> {
  late Story _story;
  bool _loadingDetail = false;
  bool _loadingEpisodes = false;
  List<Episode> _episodes = const [];
  int _episodeDone = 0;
  int _episodeTotal = 0;
  bool _isFavorite = false;
  Set<String> _watched = const {};
  String? _error;

  @override
  void initState() {
    super.initState();
    _story = widget.story;
    _loadFavorite();
    _loadWatched();
    if (_story.description == null || _story.tags.isEmpty || _story.episodeCount == null) {
      _loadDetail();
    }
  }

  Future<void> _loadWatched() async {
    final set = await WatchedService.load();
    if (mounted) setState(() => _watched = set);
  }

  Future<void> _loadFavorite() async {
    final fav = await FavoritesService.isFavorite(_story.url);
    if (mounted) setState(() => _isFavorite = fav);
  }

  Future<void> _toggleFavorite() async {
    if (_isFavorite) {
      await FavoritesService.remove(_story.url);
    } else {
      await FavoritesService.add(_story);
    }
    if (mounted) setState(() => _isFavorite = !_isFavorite);
  }

  Future<void> _loadDetail() async {
    setState(() => _loadingDetail = true);
    try {
      final detail = await NartodramaService.fetchStoryDetail(_story.url);
      if (!mounted) return;
      setState(() => _story = detail);
      _loadFavorite();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loadingDetail = false);
    }
  }

  Future<void> _loadEpisodes() async {
    setState(() {
      _loadingEpisodes = true;
      _error = null;
    });
    try {
      final episodes = await NartodramaService.extract(_story.url, onProgress: (done, total) {
        if (mounted) {
          setState(() {
            _episodeDone = done;
            _episodeTotal = total;
          });
        }
      });
      if (!mounted) return;
      setState(() => _episodes = episodes);
      _loadWatched();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loadingEpisodes = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_story.title),
        actions: [
          IconButton(
            icon: Icon(_isFavorite ? Icons.star : Icons.star_border),
            tooltip: _isFavorite ? 'Retirer des favoris' : 'Ajouter aux favoris',
            onPressed: _toggleFavorite,
          ),
        ],
      ),
      body: SingleChildScrollView(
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
            Text(_story.title, style: Theme.of(context).textTheme.titleLarge),
            if (_story.tags.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _story.tags
                    .map((t) => Chip(label: Text(t)))
                    .toList(),
              ),
            ],
            const SizedBox(height: 12),
            if (_loadingDetail)
              const Center(child: CircularProgressIndicator())
            else if (_story.description != null)
              Text(_story.description!),
            if (_story.episodeCount != null) ...[
              const SizedBox(height: 8),
              Text('${_story.episodeCount} épisodes',
                  style: Theme.of(context).textTheme.titleMedium),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: Colors.red)),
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
            if (_episodes.isEmpty && !_loadingEpisodes)
              FilledButton.icon(
                onPressed: _loadEpisodes,
                icon: const Icon(Icons.download),
                label: Text(_story.episodeCount != null
                    ? 'Charger les épisodes (${_story.episodeCount})'
                    : 'Charger les épisodes'),
              )
            else if (_episodes.isNotEmpty) ...[
              Text('Épisodes', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: _episodes.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (ctx, i) {
                  final ep = _episodes[i];
                  final watched = _watched.contains(ep.url);
                  return ListTile(
                    leading: watched
                        ? const CircleAvatar(
                            backgroundColor: Colors.green,
                            child: Icon(Icons.check, color: Colors.white),
                          )
                        : CircleAvatar(child: Text('${ep.number}')),
                    title: Text(ep.title,
                        style: TextStyle(
                          color: watched ? Colors.grey : null,
                          decoration: watched ? TextDecoration.lineThrough : null,
                        )),
                    trailing: IconButton(
                      icon: const Icon(Icons.play_arrow),
                      tooltip: 'Regarder',
                      onPressed: () async {
                        final navigator = Navigator.of(context);
                        await WatchedService.markWatched(ep.url);
                        if (!mounted) return;
                        setState(() => _watched = {..._watched, ep.url});
                        await navigator.push(
                          MaterialPageRoute(
                            builder: (_) => PlayerScreen(episode: ep, playlist: _episodes),
                          ),
                        );
                        if (mounted) _loadWatched();
                      },
                    ),
                    onTap: () async {
                      final navigator = Navigator.of(context);
                      await WatchedService.markWatched(ep.url);
                      if (!mounted) return;
                      setState(() => _watched = {..._watched, ep.url});
                      await navigator.push(
                        MaterialPageRoute(
                          builder: (_) => PlayerScreen(episode: ep, playlist: _episodes),
                        ),
                      );
                      if (mounted) _loadWatched();
                    },
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}
