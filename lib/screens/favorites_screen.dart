import 'package:material_ui/material_ui.dart';

import '../models/story.dart';
import '../services/database_service.dart';
import '../services/favorites_service.dart';
import '../widgets/story_card.dart';
import '../services/story_navigation.dart';

class FavoritesScreen extends StatefulWidget {
  const FavoritesScreen({super.key, this.active = true});

  final bool active;

  @override
  State<FavoritesScreen> createState() => _FavoritesScreenState();
}

class _FavoritesScreenState extends State<FavoritesScreen> {
  List<Story> _favorites = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    if (widget.active) _load();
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

  @override
  void didUpdateWidget(covariant FavoritesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent || _favorites.isEmpty) setState(() => _loading = true);
    try {
      final list = await FavoritesService.load();
      if (!mounted) return;
      final sorted = [
        ...list,
      ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      setState(() {
        _favorites = sorted;
        _loading = false;
      });
    } catch (e) {
      debugPrint('favorites load failed: $e');
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _remove(int index) async {
    await FavoritesService.remove(_favorites[index].url);
    await _load();
  }

  void _open(int index) {
    final s = _favorites[index];
    selectedStoryNotifier.value = s;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Favoris')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: () => _load(silent: true),
              child: _favorites.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: const [
                        SizedBox(
                          height: 360,
                          child: Center(child: Text('Aucun favori')),
                        ),
                      ],
                    )
                  : StoryGrid(
                      stories: _favorites,
                      onTap: _open,
                      onRemove: _remove,
                      onLongPress: _remove,
                    ),
            ),
    );
  }
}
