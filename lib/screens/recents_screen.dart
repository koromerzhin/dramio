import 'package:material_ui/material_ui.dart';

import '../models/story.dart';
import '../services/database_service.dart';
import '../services/nartodrama_service.dart';
import '../widgets/story_card.dart';
import '../services/story_navigation.dart';

class RecentsScreen extends StatefulWidget {
  const RecentsScreen({super.key});

  @override
  State<RecentsScreen> createState() => _RecentsScreenState();
}

class _RecentsScreenState extends State<RecentsScreen> {
  List<Story> _stories = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
    DatabaseService.changeNotifier.addListener(_onDatabaseChanged);
  }

  void _onDatabaseChanged() {
    if (mounted) _load();
  }

  @override
  void dispose() {
    DatabaseService.changeNotifier.removeListener(_onDatabaseChanged);
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent || _stories.isEmpty) setState(() => _loading = true);
    final recents = await DatabaseService.instance.getRecents();
    if (!mounted) {
      return;
    }
    setState(() {
      _stories = recents;
      _loading = false;
    });
    if (silent) {
      await _enrich();
    } else {
      _enrich();
    }
  }

  Future<void> _enrich() async {
    for (var i = 0; i < _stories.length; i++) {
      final s = _stories[i];
      if (s.description != null &&
          s.tags.isNotEmpty &&
          s.episodeCount != null) {
        continue;
      }
      try {
        final detail = await NartodramaService.fetchStoryDetail(s.url);
        if (!mounted) {
          return;
        }
        await DatabaseService.instance.upsertStory(null, detail.story);
        setState(() => _stories[i] = detail.story);
      } catch (_) {}
    }
  }

  Future<void> _clear() async {
    final db = await DatabaseService.instance.db;
    await db.delete('recents');
    await _load();
  }

  int _crossAxisCount(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    if (w >= 1200) return 6;
    if (w >= 900) return 5;
    if (w >= 600) return 4;
    if (w >= 400) return 3;
    return 2;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Récents'),
        actions: [
          IconButton(icon: const Icon(Icons.delete_sweep), onPressed: _clear),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: () => _load(silent: true),
              child: _stories.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: const [
                        SizedBox(
                          height: 360,
                          child: Center(child: Text('Aucun historique')),
                        ),
                      ],
                    )
                  : GridView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(8),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: _crossAxisCount(context),
                        childAspectRatio: 0.72,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                      ),
                      itemCount: _stories.length,
                      itemBuilder: (ctx, i) {
                        final story = _stories[i];
                        return StoryCard(
                          story: story,
                          onTap: () => selectedStoryNotifier.value = story,
                        );
                      },
                    ),
            ),
    );
  }
}
