import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/story.dart';
import '../services/app_settings.dart';
import '../services/database_service.dart';
import '../services/notification_service.dart';
import '../services/favorites_service.dart';
import '../services/nartodrama_service.dart';
import '../widgets/story_card.dart';
import '../services/story_navigation.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int get _pageSize => AppSettings.instance.catalogPageSize.value;
  int _page = 1;
  late int _visibleCount = _pageSize;
  String _query = '';
  final TextEditingController _searchController = TextEditingController();
  late final ScrollController _scrollController = ScrollController()..addListener(_onScroll);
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

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.extentAfter < 300 &&
        _visibleCount < _stories.length) {
      setState(() {
        _visibleCount = (_visibleCount + _pageSize).clamp(0, _stories.length);
      });
    }
  }

  List<Story> get _filteredStories {
    final q = _query.trim().toLowerCase();
    final list = q.isEmpty
        ? List<Story>.from(_stories)
        : _stories.where((s) => s.title.toLowerCase().contains(q)).toList();
    switch (AppSettings.instance.catalogSort.value) {
      case 'alpha':
        list.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
        break;
      case 'episodes':
        list.sort((a, b) => (b.episodeCount ?? 0).compareTo(a.episodeCount ?? 0));
        break;
      case 'recent':
      default:
        break; // garde l'ordre de la base (updated_at DESC)
    }
    return list;
  }

  Future<void> _toggleFavoriteFromGrid(Story story) async {
    final index = _stories.indexWhere((s) => s.url == story.url);
    if (index < 0) return;
    await HapticFeedback.mediumImpact();
    if (story.isFavorite) {
      await FavoritesService.remove(story.url);
      if (!mounted) return;
      setState(() {
        _stories[index] = story.copyWith(isFavorite: false);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Retiré des favoris')),
      );
    } else {
      await FavoritesService.add(story);
      if (!mounted) return;
      setState(() {
        _stories.removeAt(index);
        if (_visibleCount > _pageSize) _visibleCount -= 1;
        _visibleCount = _visibleCount.clamp(0, _stories.length).toInt();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${story.title} ajouté aux favoris · récupération des épisodes…')),
      );
      unawaited(FavoritesService.fetchAndStoreEpisodes(story).then((n) {
        NotificationService.show(
          title: 'Favori prêt : ${story.title}',
          body: n > 0 ? '$n épisodes récupérés.' : 'Les données des épisodes n’ont pas pu être récupérées pour le moment.',
        );
      }));
    }
  }

  void _goToPage(int target) {
    final filtered = _filteredStories;
    final totalPages = (filtered.length / _pageSize).ceil().clamp(1, 9999);
    final page = target.clamp(1, totalPages);
    final targetCount = (page * _pageSize).clamp(0, filtered.length);
    setState(() {
      _page = page;
      if (targetCount > _visibleCount) _visibleCount = targetCount;
    });
    if (_scrollController.hasClients) {
      final width = MediaQuery.of(context).size.width;
      final cross = StoryGrid.crossAxisCountFor(width);
      final cellWidth = (width - 16 - (cross - 1) * 8) / cross;
      final rowHeight = cellWidth / 0.62 + 8;
      final offset = ((page - 1) * _pageSize ~/ cross) * rowHeight;
      _scrollController.animateTo(
        offset.clamp(0.0, _scrollController.position.maxScrollExtent).toDouble(),
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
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
          final filtered = cached.where((s) => !s.isFavorite).toList();
          setState(() {
            _stories = filtered;
            _page = 1;
            _visibleCount = _pageSize;
          });
          return;
        }
      }
      final catalog = await NartodramaService.fetchStories();
      if (!mounted) return;
      await DatabaseService.instance.saveTaxonomy('tag', catalog.tags);
      await DatabaseService.instance.saveTaxonomy('genre', catalog.genres);
      await DatabaseService.instance.saveTaxonomy(
        'provider',
        catalog.providers,
      );
      final urls = catalog.stories.map((s) => s.url).toSet();
      for (final s in catalog.stories) {
        await DatabaseService.instance.upsertStory(null, s);
      }
      for (final entry in catalog.storyGenres.entries.where(
        (e) => urls.contains(e.key),
      )) {
        await DatabaseService.instance.linkStoryTaxonomy(
          entry.key,
          genres: entry.value,
        );
      }
      for (final entry in catalog.storyProviders.entries.where(
        (e) => urls.contains(e.key),
      )) {
        await DatabaseService.instance.linkStoryTaxonomy(
          entry.key,
          providers: entry.value,
        );
      }
      final favUrls = (await DatabaseService.instance.getFavorites())
          .map((s) => s.url)
          .toSet();
      if (!mounted) return;
      final fresh = (await DatabaseService.instance.getStories())
          .where((s) => !favUrls.contains(s.url))
          .toList();
      if (!mounted) return;
      setState(() {
        _stories = fresh.isNotEmpty ? fresh : catalog.stories.where((s) => !favUrls.contains(s.url)).toList();
        _page = 1;
        _visibleCount = _pageSize;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _loadingStories = false);
      }
    }
  }

  void _openStory(Story story) {
    _saveRecent(story);
    selectedStoryNotifier.value = story;
  }

  Widget _buildPagedGrid() {
    return ListenableBuilder(
      listenable: Listenable.merge([AppSettings.instance.catalogPageSize, AppSettings.instance.catalogSort]),
      builder: (ctx, _) {
        final filtered = _filteredStories;
        final end = _visibleCount.clamp(0, filtered.length);
        final shownStories = filtered.sublist(0, end);
        final hasMore = end < filtered.length;
        final totalPages = (filtered.length / _pageSize).ceil().clamp(1, 9999);
        return Column(
          children: [
            Expanded(
              child: GestureDetector(
                onHorizontalDragEnd: (details) {
                  final v = details.primaryVelocity ?? 0;
                  if (v < -200) {
                    _goToPage(_page + 1);
                  } else if (v > 200) {
                    _goToPage(_page - 1);
                  }
                },
                child: RefreshIndicator(
                  onRefresh: () => _loadStories(force: true),
                  child: filtered.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: const [
                            SizedBox(height: 160),
                            Center(child: Text('Aucune histoire ne correspond à votre recherche')),
                          ],
                        )
                      : StoryGrid(
                          controller: _scrollController,
                          stories: shownStories,
                          onTap: (i) => _openStory(shownStories[i]),
                          onLongPress: (i) => _toggleFavoriteFromGrid(shownStories[i]),
                        ),
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  hasMore
                      ? '$end / ${filtered.length} histoires · défilez ou glissez pour voir plus'
                      : '${filtered.length} histoires (page $_page / $totalPages)',
                  textAlign: TextAlign.center,
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dramio'),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.sort),
            tooltip: 'Trier le catalogue',
            initialValue: AppSettings.instance.catalogSort.value,
            onSelected: (v) => AppSettings.instance.setCatalogSort(v),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'alpha', child: Text('Alphabétique (A → Z)')),
              PopupMenuItem(value: 'recent', child: Text('Mises à jour récentes')),
              PopupMenuItem(value: 'episodes', child: Text('Nombre d’épisodes')),
            ],
          ),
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
                title: const Text('Astuces'),
                content: const Text(
                  "• Appui long sur une carte : ajouter/retirer des favoris.\n"
                  "• Glisser gauche/droite : page suivante/précédente.\n"
                  "• Défiler vers le bas : charger plus d’histoires.\n"
                  "• Tirer vers le bas : mettre à jour le catalogue.\n"
                  "• Loupe / icône tri : filtrer par titre ou changer le tri.\n"
                  "• Glisser gauche/droite sur la barre du bas : changer d’onglet (Favoris, Récents, Paramètres : partout).",
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('OK'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Rechercher un titre dans le catalogue…',
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                border: const OutlineInputBorder(),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() {
                            _query = '';
                            _page = 1;
                            _visibleCount = _pageSize;
                          });
                        },
                      ),
              ),
              onChanged: (v) => setState(() {
                _query = v;
                _page = 1;
                _visibleCount = _pageSize;
              }),
            ),
          ),
          if (_error != null) ...[
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  Text(_error!, style: const TextStyle(color: Colors.red)),
                  TextButton(
                    onPressed: _loadingStories ? null : _loadStories,
                    child: const Text('Réessayer'),
                  ),
                ],
              ),
            ),
          ],
          Expanded(
            child: _loadingStories
                ? const Center(child: CircularProgressIndicator())
                : _stories.isEmpty
                ? const Center(child: Text('Aucune histoire trouvée'))
                : _buildPagedGrid(),
          ),
        ],
      ),
    );
  }
}
