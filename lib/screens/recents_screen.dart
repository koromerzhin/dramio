import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/story.dart';
import '../services/nartodrama_service.dart';
import '../widgets/story_card.dart';
import 'story_detail_screen.dart';

class RecentsScreen extends StatefulWidget {
  const RecentsScreen({super.key});

  @override
  State<RecentsScreen> createState() => _RecentsScreenState();
}

class _RecentsScreenState extends State<RecentsScreen> {
  List<String> _urls = [];
  List<Story?> _stories = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final prefs = await SharedPreferences.getInstance();
    final urls = prefs.getStringList('recent_urls') ?? [];
    setState(() {
      _urls = urls;
      _stories = List<Story?>.filled(urls.length, null);
      _loading = false;
    });
    _enrich();
  }

  Future<void> _enrich() async {
    for (var i = 0; i < _urls.length; i++) {
      try {
        final detail = await NartodramaService.fetchStoryDetail(_urls[i]);
        if (!mounted) return;
        setState(() => _stories[i] = detail);
      } catch (_) {}
    }
  }

  Future<void> _clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('recent_urls', []);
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
          : _urls.isEmpty
              ? const Center(child: Text('Aucun historique'))
              : GridView.builder(
                  padding: const EdgeInsets.all(8),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: _crossAxisCount(context),
                    childAspectRatio: 0.62,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                  ),
                  itemCount: _urls.length,
                  itemBuilder: (ctx, i) {
                    final story = _stories[i];
                    if (story == null) {
                      return Card(
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const CircularProgressIndicator(strokeWidth: 2),
                              const SizedBox(height: 8),
                              Padding(
                                padding: const EdgeInsets.all(8),
                                child: Text(_urls[i], maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11)),
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                    return StoryCard(
                      story: story,
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoryDetailScreen(story: story))),
                    );
                  },
                ),
    );
  }
}