import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/story.dart';
import '../services/nartodrama_service.dart';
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
              : ListView.builder(
                  itemCount: _urls.length,
                  itemBuilder: (ctx, i) {
                    final story = _stories[i];
                    return Card(
                      child: ListTile(
                        leading: story == null
                            ? const SizedBox(width: 56, height: 80, child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
                            : ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.network(
                                  story.imageUrl,
                                  width: 56,
                                  height: 80,
                                  fit: BoxFit.cover,
                                  errorBuilder: (c, e, st) => const SizedBox(width: 56, height: 80, child: Icon(Icons.broken_image_outlined)),
                                ),
                              ),
                        title: Text(story?.title ?? _urls[i], maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: story == null ? null : (story.tags.isEmpty ? null : Wrap(spacing: 4, runSpacing: 4, children: story.tags.map((t) => Chip(label: Text(t, style: const TextStyle(fontSize: 11)), visualDensity: VisualDensity.compact, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap)).toList())),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: story == null ? null : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoryDetailScreen(story: story))),
                      ),
                    );
                  },
                ),
    );
  }
}
