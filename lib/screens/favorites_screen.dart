import 'package:material_ui/material_ui.dart';

import '../models/story.dart';
import '../services/favorites_service.dart';
import 'story_detail_screen.dart';

class FavoritesScreen extends StatefulWidget {
  const FavoritesScreen({super.key});

  @override
  State<FavoritesScreen> createState() => _FavoritesScreenState();
}

class _FavoritesScreenState extends State<FavoritesScreen> {
  List<Story> _favorites = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final list = await FavoritesService.load();
    if (!mounted) return;
    setState(() {
      _favorites = list;
      _loading = false;
    });
  }

  Future<void> _remove(String url) async {
    await FavoritesService.remove(url);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Favoris')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _favorites.isEmpty
              ? const Center(child: Text('Aucun favori'))
              : ListView.builder(
                  itemCount: _favorites.length,
                  itemBuilder: (ctx, i) {
                    final s = _favorites[i];
                    return Card(
                      child: ListTile(
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.network(
                            s.imageUrl,
                            width: 56,
                            height: 80,
                            fit: BoxFit.cover,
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
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _remove(s.url),
                        ),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => StoryDetailScreen(story: s)),
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
