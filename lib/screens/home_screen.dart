import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/story.dart';
import '../services/nartodrama_service.dart';
import '../widgets/story_card.dart';
import 'story_detail_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _loadingStories = true;
  String? _error;
  List<Story> _stories = [];

  @override
  void initState() {
    super.initState();
    _loadStories();
  }

  Future<void> _saveRecent(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getStringList('recent_urls') ?? [];
    final list = [url, ...existing.where((u) => u != url)].take(10).toList();
    await prefs.setStringList('recent_urls', list);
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
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) ...[
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  Text(_error!, style: const TextStyle(color: Colors.red)),
                  TextButton(onPressed: _loadingStories ? null : _loadStories, child: const Text('Réessayer')),
                ],
              ),
            ),
          ],
          Expanded(
            child: _loadingStories
                ? const Center(child: CircularProgressIndicator())
                : _stories.isEmpty
                    ? const Center(child: Text('Aucune histoire trouvée'))
                    : StoryGrid(
                        stories: _stories,
                        onTap: _openStory,
                      ),
          ),
        ],
      ),
    );
  }
}