import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/story.dart';
import '../services/nartodrama_service.dart';
import 'episodes_screen.dart';
import 'story_detail_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _controller = TextEditingController();
  bool _loading = false;
  bool _loadingStories = true;
  String? _error;
  List<String> _recent = [];
  List<Story> _stories = [];


  @override
  void initState() {
    super.initState();
    _loadRecent();
    _loadStories();
  }

  Future<void> _loadRecent() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() => _recent = prefs.getStringList('recent_urls') ?? []);
  }

  Future<void> _saveRecent(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final list = [url, ..._recent.where((u) => u != url)].take(10).toList();
    await prefs.setStringList('recent_urls', list);
    setState(() => _recent = list);
  }

  Future<void> _loadStories() async {
    setState(() {
      _loadingStories = true;
      _error = null;
    });
    try {
      final stories = await NartodramaService.fetchStories();
      if (!mounted) return;
      setState(() => _stories = stories);
      _enrichStories();
    } catch (e) {
      if (mounted) { setState(() => _error = e.toString()); }
    } finally {
      if (mounted) { setState(() => _loadingStories = false); }
    }
  }

  Future<void> _enrichStories() async {
    const concurrency = 3;
    for (var i = 0; i < _stories.length; i += concurrency) {
      if (!mounted) return;
      final end = (i + concurrency).clamp(0, _stories.length);
      await Future.wait(List.generate(end - i, (k) {
        final idx = i + k;
        return () async {
          try {
            final detail = await NartodramaService.fetchStoryDetail(_stories[idx].url);
            if (!mounted) return;
            setState(() {
              _stories[idx] = _stories[idx].copyWith(description: detail.description, tags: detail.tags);
            });
          } catch (_) {}
        }();
      }));
    }
  }

  void _openStory(int index) {
    final story = _stories[index];
    _saveRecent(story.url);
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StoryDetailScreen(story: story),
      ),
    );
  }

  Future<void> _fetch() async {
    final url = _controller.text.trim();
    if (url.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final episodes = await NartodramaService.extract(url);
      if (!mounted) return;
      await _saveRecent(url);
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => EpisodesScreen(seriesUrl: url, episodes: episodes),
        ),
      );
    } catch (e) {
      if (mounted) { setState(() => _error = e.toString()); }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('ShowDrama'),
        actions: [
          IconButton(
            icon: const Icon(Icons.help_outline),
            tooltip: 'Aide',
            onPressed: () => showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Mettre en favoris'),
                content: const Text(
                  "Ouvrez une histoire, puis appuyez sur l'étoile en haut a droite de la fiche pour l'ajouter aux favoris. "
                  "Retrouvez-les dans l'onglet Favoris en bas.",
                ),
                actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
              ),
            ),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _controller,
              decoration: const InputDecoration(
                labelText: 'URL de série nartodrama.com',
                hintText: 'https://nartodrama.com/detail/watch/mon-drama',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (_) => _fetch(),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _loading ? null : _fetch,
              child: _loading
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Récupérer les épisodes'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: Colors.red)),
              const SizedBox(height: 4),
              TextButton(onPressed: _loadingStories ? null : _loadStories, child: const Text('Réessayer')),
            ],
            const SizedBox(height: 12),
            Expanded(
              child: _loadingStories
                  ? const Center(child: CircularProgressIndicator())
                  : _stories.isEmpty
                      ? const Center(child: Text('Aucune histoire trouvée'))
                      : ListView.builder(
                          itemCount: _stories.length,
                          itemBuilder: (ctx, i) {
                            final s = _stories[i];
                            return Card(
                              child: ListTile(
                                leading: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.network(
                                    s.imageUrl,
                                    width: 56,
                                    height: 80,
                                    fit: BoxFit.cover,
                                    loadingBuilder: (ctx, child, progress) {
                                      if (progress == null) return child;
                                      return const SizedBox(
                                        width: 56,
                                        height: 80,
                                        child: Center(
                                          child: SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(strokeWidth: 2),
                                          ),
                                        ),
                                      );
                                    },
                                    errorBuilder: (c, e, st) => const SizedBox(
                                      width: 56,
                                      height: 80,
                                      child: Icon(Icons.broken_image_outlined),
                                    ),
                                  ),
                                ),
                                title: Text(s.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                                subtitle: s.tags.isEmpty
                                    ? null
                                    : Wrap(
                                        spacing: 4,
                                        runSpacing: 4,
                                        children: s.tags
                                            .map((t) => Chip(
                                                  label: Text(t, style: const TextStyle(fontSize: 11)),
                                                  visualDensity: VisualDensity.compact,
                                                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                                ))
                                            .toList(),
                                      ),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () => _openStory(i),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
