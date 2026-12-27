import 'package:material_ui/material_ui.dart';

import '../models/story.dart';
import '../services/favorites_service.dart';
import '../services/nartodrama_service.dart';
import 'episodes_screen.dart';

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
  bool _isFavorite = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _story = widget.story;
    _loadFavorite();
    if (_story.description == null || _story.tags.isEmpty) {
      _loadDetail();
    }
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
      setState(() => _story = _story.copyWith(description: detail.description, tags: detail.tags));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loadingDetail = false);
    }
  }

  Future<void> _openEpisodes() async {
    setState(() {
      _loadingEpisodes = true;
      _error = null;
    });
    try {
      final episodes = await NartodramaService.extract(_story.url);
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => EpisodesScreen(seriesUrl: _story.url, episodes: episodes),
        ),
      );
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
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: Colors.red)),
            ],
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _loadingEpisodes ? null : _openEpisodes,
              icon: _loadingEpisodes
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.play_arrow),
              label: const Text('Voir les épisodes'),
            ),
          ],
        ),
      ),
    );
  }
}
