import 'package:material_ui/material_ui.dart';


import '../models/story.dart';
import '../services/database_service.dart';
import '../services/nartodrama_service.dart';
import '../widgets/story_card.dart';
import '../services/story_navigation.dart';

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
    selectedStoryNotifier.addListener(_onStoryClosed);
    DatabaseService.changeNotifier.addListener(_onDatabaseChanged);
  }

  void _onStoryClosed() {
    if (selectedStoryNotifier.value == null && mounted) {
      _loadStories();
    }
  }

  void _onDatabaseChanged() {
    if (mounted) _loadStories();
  }

  @override
  void dispose() {
    selectedStoryNotifier.removeListener(_onStoryClosed);
    DatabaseService.changeNotifier.removeListener(_onDatabaseChanged);
    super.dispose();
  }

  Future<void> _saveRecent(Story story) async {
    await DatabaseService.instance.upsertStory(null, story);
    await DatabaseService.instance.addRecent(story.url);
  }

  Future<void> _loadStories({bool force = false}) async {
    setState(() {
      _loadingStories = true;
      _error = null;
    });
    try {
      if (!force) {
        final cached = await DatabaseService.instance.getStories();
        if (cached.isNotEmpty) {
          if (!mounted) return;
          final sorted = cached.where((s) => !s.isFavorite).toList()
            ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
          setState(() => _stories = sorted);
          return;
        }
      }
      final catalog = await NartodramaService.fetchStories();
      if (!mounted) return;
      await DatabaseService.instance.saveTaxonomy('tag', catalog.tags);
      await DatabaseService.instance.saveTaxonomy('genre', catalog.genres);
      await DatabaseService.instance.saveTaxonomy('provider', catalog.providers);
      final urls = catalog.stories.map((s) => s.url).toSet();
      for (final s in catalog.stories) {
        await DatabaseService.instance.upsertStory(null, s);
      }
      for (final entry in catalog.storyGenres.entries.where((e) => urls.contains(e.key))) {
        await DatabaseService.instance.linkStoryTaxonomy(entry.key, genres: entry.value);
      }
      for (final entry in catalog.storyProviders.entries.where((e) => urls.contains(e.key))) {
        await DatabaseService.instance.linkStoryTaxonomy(entry.key, providers: entry.value);
      }
      final favUrls = (await DatabaseService.instance.getFavorites()).map((s) => s.url).toSet();
      if (!mounted) return;
      final sorted = catalog.stories.where((s) => !favUrls.contains(s.url)).toList()
        ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      setState(() => _stories = sorted);
    } catch (e) {
      if (mounted) { setState(() => _error = e.toString()); }
    } finally {
      if (mounted) { setState(() => _loadingStories = false); }
    }
  }

  void _openStory(int index) {
    final story = _stories[index];
    _saveRecent(story);
    selectedStoryNotifier.value = story;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dramio'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Mettre à jour le catalogue',
            onPressed: _loadingStories ? null : () => _loadStories(force: true),
          ),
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