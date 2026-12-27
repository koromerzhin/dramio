import 'package:material_ui/material_ui.dart';

import '../models/story.dart';
import '../services/favorites_service.dart';
import '../widgets/story_card.dart';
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

  Future<void> _remove(int index) async {
    await FavoritesService.remove(_favorites[index].url);
    await _load();
  }

  void _open(int index) {
    final s = _favorites[index];
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => StoryDetailScreen(story: s)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Favoris')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _favorites.isEmpty
              ? const Center(child: Text('Aucun favori'))
              : StoryGrid(
                  stories: _favorites,
                  onTap: _open,
                  onRemove: _remove,
                ),
    );
  }
}