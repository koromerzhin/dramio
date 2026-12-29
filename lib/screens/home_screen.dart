import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/catalog.dart';
import '../models/story.dart';
import '../services/app_settings.dart';
import '../services/database_service.dart';
import '../services/notification_service.dart';
import '../services/favorites_service.dart';
import '../services/nartodrama_service.dart';
import '../services/share_link_service.dart';
import '../widgets/story_card.dart';
import '../services/story_navigation.dart';
import '../services/update_service.dart';
import 'search_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 4, vsync: this)
    ..addListener(_onInnerTabChanged);
  List<Story>? _siteResults;
  bool _searchingSite = false;
  int get _pageSize => AppSettings.instance.catalogPageSize.value;
  int _page = 1;
  late int _visibleCount = _pageSize;
  String _query = '';
  final TextEditingController _searchController = TextEditingController();
  late final ScrollController _scrollController = ScrollController()
    ..addListener(_onScroll);
  bool _loadingStories = true;
  String? _error;
  List<Story> _stories = [];
  Map<String, Set<String>> _storyGenres = {};
  List<String> _linkedGenres = [];
  String? _selectedGenre;
  String? _catalogProgress;
  Timer? _dbReloadDebounce;

  @override
  void initState() {
    super.initState();
    _loadStories();
    selectedStoryNotifier.addListener(_onStoryClosed);
    DatabaseService.changeNotifier.addListener(_onDatabaseChanged);
  }

  void _onStoryClosed() {
    if (selectedStoryNotifier.value == null && mounted) {
      _reloadFromDb();
    }
  }

  void _onInnerTabChanged() {
    if (mounted) setState(() {});
  }

  void _onDatabaseChanged() {
    _dbReloadDebounce?.cancel();
    _dbReloadDebounce = Timer(const Duration(milliseconds: 400), () {
      if (mounted) _reloadFromDb();
    });
  }

  Future<void> _reloadFromDb() async {
    final cached = await DatabaseService.instance.getStories();
    final genresMap = await DatabaseService.instance.getStoryGenresMap();
    final linkedGenres = await DatabaseService.instance.getLinkedGenres();
    if (!mounted) return;
    final filtered = cached.where((s) => !s.isFavorite).toList();
    setState(() {
      _stories = filtered;
      _storyGenres = genresMap;
      _linkedGenres = linkedGenres;
      if (_selectedGenre != null && !linkedGenres.contains(_selectedGenre)) {
        _selectedGenre = null;
      }
      _loadingStories = false;
    });
  }

  void _selectGenre(String? genre) {
    setState(() {
      _selectedGenre = genre;
      _page = 1;
      _visibleCount = _pageSize;
    });
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final total = _filteredStories.length;
    if (_scrollController.position.extentAfter < 300 && _visibleCount < total) {
      setState(() {
        _visibleCount = (_visibleCount + _pageSize).clamp(0, total);
      });
    }
  }

  List<Story> get _filteredStories {
    final q = _query.trim().toLowerCase();
    final source = _siteResults ?? _stories;
    final base = source.where((s) {
      if (_siteResults == null &&
          _selectedGenre != null &&
          !(_storyGenres[s.url]?.contains(_selectedGenre) ?? false)) {
        return false;
      }
      if (q.isNotEmpty && !s.title.toLowerCase().contains(q)) {
        return false;
      }
      return true;
    });
    final list = base.toList();
    switch (AppSettings.instance.catalogSort.value) {
      case 'alpha':
        list.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
        break;
      case 'episodes':
        list.sort(
          (a, b) => (b.episodeCount ?? 0).compareTo(a.episodeCount ?? 0),
        );
        break;
      case 'recent':
      default:
        break;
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
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Retiré des favoris')));
    } else {
      await FavoritesService.add(story);
      if (!mounted) return;
      setState(() {
        _stories.removeAt(index);
        if (_visibleCount > _pageSize) _visibleCount -= 1;
        _visibleCount = _visibleCount.clamp(0, _stories.length).toInt();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${story.title} ajouté aux favoris · récupération des épisodes…',
          ),
        ),
      );
      unawaited(
        FavoritesService.fetchAndStoreEpisodes(story).then((n) {
          NotificationService.show(
            title: 'Favori prêt : ${story.title}',
            body: n > 0 ? '$n épisodes récupérés.' : 'Les données des épisodes n’ont pas pu être récupérées pour le moment.',
          );
        }),
      );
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
      final rowHeight = cellWidth / 0.72 + 8;
      final offset = ((page - 1) * _pageSize ~/ cross) * rowHeight;
      _scrollController.animateTo(
        offset
            .clamp(0.0, _scrollController.position.maxScrollExtent)
            .toDouble(),
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  void dispose() {
    _tabs.dispose();
    _dbReloadDebounce?.cancel();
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
    if (!force) {
      await _reloadFromDb();
      if (_stories.isNotEmpty) return;
    }
    final hadData = _stories.isNotEmpty;
    setState(() {
      _loadingStories = !hadData;
      _error = null;
      _catalogProgress = 'Import du catalogue complet…';
    });
    try {
      // 1. Catalogue local riche via HTTP (/genre/<slug> pages 1..10, genres, nb épisodes, affiches).
      try {
        await NartodramaService.fetchLocalCatalog(
          pagesPerGenre: 10,
          onProgress: (n, done, total) {
            if (!mounted) return;
            setState(() {
              _catalogProgress =
                  'Import catalogue : $n histoires (genres $done/$total)…';
            });
          },
        );
      } catch (e) {
        debugPrint('local catalog import failed: $e');
      }
      // 2. Enrichissement page d'accueil (dernières sorties, fournisseurs, tags globaux) — best effort.
      try {
        final catalog = await NartodramaService.fetchStories();
        await DatabaseService.instance.saveTaxonomy('tag', catalog.tags);
        await DatabaseService.instance.saveTaxonomy('genre', catalog.genres);
        await DatabaseService.instance.saveTaxonomy(
          'provider',
          catalog.providers,
        );
        for (final s in catalog.stories) {
          await DatabaseService.instance.upsertStory(null, s);
        }
        await DatabaseService.instance.upsertCatalogCards([
          for (final s in catalog.stories)
            CatalogCard(
              story: s,
              genres: catalog.storyGenres[s.url] ?? const [],
            ),
        ]);
      } catch (e) {
        debugPrint('homepage catalog fetch failed: $e');
      }
    } finally {
      if (mounted) {
        setState(() {
          _catalogProgress = null;
          _loadingStories = false;
          _page = 1;
        });
        await _reloadFromDb();
      }
    }
  }

  void _openStory(Story story) {
    _saveRecent(story);
    selectedStoryNotifier.value = story;
  }

  Future<void> _onCardLongPress(Story story, String url) async {
    if (_siteResults == null) {
      await _toggleFavoriteFromGrid(story);
      return;
    }
    await toggleStoryFavorite(
      context,
      story,
      onChanged: (fav) {
        if (!mounted) return;
        setState(() {
          final list = _siteResults;
          if (list != null) {
            _siteResults = [
              for (final s in list)
                s.url == url ? s.copyWith(isFavorite: fav) : s,
            ];
          }
        });
      },
    );
  }

  Widget _buildPagedGrid() {
    return ListenableBuilder(
      listenable: Listenable.merge([
        AppSettings.instance.catalogPageSize,
        AppSettings.instance.catalogSort,
      ]),
      builder: (ctx, _) {
        final filtered = _filteredStories;
        final end = _visibleCount.clamp(0, filtered.length);
        final shownStories = filtered.sublist(0, end);
        final hasMore = end < filtered.length;
        final totalPages = (filtered.length / _pageSize).ceil().clamp(1, 9999);
        return Column(
          children: [
            if (_siteResults != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 2,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Résultats pour « ${_query.trim()} » (${_siteResults!.length})',
                        style: Theme.of(ctx).textTheme.titleSmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    TextButton(
                      onPressed: _clearUnifiedSearch,
                      child: const Text('Tout le catalogue'),
                    ),
                  ],
                ),
              ),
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
                            Center(
                              child: Text(
                                'Aucune histoire ne correspond à votre recherche',
                              ),
                            ),
                          ],
                        )
                      : StoryGrid(
                          controller: _scrollController,
                          stories: shownStories,
                          onTap: (i) => _openStory(shownStories[i]),
                          onLongPress: (i) => _onCardLongPress(
                            shownStories[i],
                            shownStories[i].url,
                          ),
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

  Future<void> _runUnifiedSearch() async {
    final q = _query.trim();
    if (q.isEmpty || _searchingSite) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _searchingSite = true);
    try {
      final favUrls = (await DatabaseService.instance.getFavorites())
          .map((f) => f.url)
          .toSet();
      final site = await NartodramaService.searchStories(q);
      if (!mounted || q != _query.trim()) {
        return;
      }
      String keyOf(Story st) {
        final m = RegExp(r'/detail/watch/([^?]+)').firstMatch(st.url);
        if (m != null) {
          return m.group(1)!;
        }
        return st.title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
      }

      final keys = <String>{};
      final dedup = <Story>[];
      final localMatches = _stories.where(
        (s) => s.title.toLowerCase().contains(q.toLowerCase()),
      );
      for (final st in [...localMatches, ...site]) {
        if (keys.add(keyOf(st))) {
          dedup.add(
            favUrls.contains(st.url) ? st.copyWith(isFavorite: true) : st,
          );
        }
      }
      setState(() {
        _siteResults = dedup;
        _visibleCount = _pageSize.clamp(0, dedup.length).toInt();
        _page = 1;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _searchingSite = false);
      }
    }
  }

  void _clearUnifiedSearch() {
    _searchController.clear();
    setState(() {
      _query = '';
      _siteResults = null;
      _page = 1;
      _visibleCount = _pageSize;
    });
  }

  Future<void> _openSharedLinkDialog() async {
    final controller = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ouvrir une histoire partagée'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'Colle un lien dramio://story?… ou https://nartodrama.com/detail/watch/…',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () async {
              final text = controller.text;
              Navigator.pop(ctx);
              final ok = await ShareLinkService.instance.openLink(text);
              if (!ok && mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Lien non reconnu : utilise un lien dramio:// ou une fiche nartodrama.com/detail/watch/…',
                    ),
                  ),
                );
              }
            },
            child: const Text('Ouvrir'),
          ),
        ],
      ),
    );
    controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final onCatalogTab = _tabs.index == 0;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dramio'),
        actions: [
          if (onCatalogTab)
            PopupMenuButton<String>(
              icon: const Icon(Icons.sort),
              tooltip: 'Trier le catalogue',
              initialValue: AppSettings.instance.catalogSort.value,
              onSelected: (v) => AppSettings.instance.setCatalogSort(v),
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'alpha',
                  child: Text('Alphabétique (A → Z)'),
                ),
                PopupMenuItem(
                  value: 'recent',
                  child: Text('Mises à jour récentes'),
                ),
                PopupMenuItem(
                  value: 'episodes',
                  child: Text('Nombre d’épisodes'),
                ),
              ],
            ),
          IconButton(
            icon: const Icon(Icons.link),
            tooltip: 'Ouvrir un lien partagé',
            onPressed: _openSharedLinkDialog,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: onCatalogTab
                ? 'Mettre à jour le catalogue'
                : 'Retour au catalogue',
            onPressed: _loadingStories && onCatalogTab
                ? null
                : () {
                    if (!onCatalogTab) {
                      _tabs.animateTo(0);
                    } else {
                      _loadStories(force: true);
                    }
                  },
          ),
          IconButton(
            icon: const Icon(Icons.help_outline),
            tooltip: 'Aide',
            onPressed: () => showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Astuces'),
                content: const Text(
                  "• Onglets Catalogue / Tags / Genres / Fournisseurs : tout est réuni ici.\n"
                  "• Appui long sur une carte : ajouter/retirer des favoris.\n"
                  "• Défiler vers le bas : charger plus d’histoires automatiquement.\n"
                  "• Tirer vers le bas : mettre à jour le catalogue.\n"
                  "• Barre de recherche : filtre local instantané ; Entrée ou loupe = recherche aussi sur tout le site.\n"
                  "• Icône tri : changer le tri du catalogue.\n"
                  "• Puces de genre : filtrer les milliers d’histoires du catalogue local.\n"
                  "• Glisser gauche/droite sur la barre du bas : changer d’onglet principal.",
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
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: const [
            Tab(text: 'Catalogue'),
            Tab(text: 'Tags'),
            Tab(text: 'Genres'),
            Tab(text: 'Fournisseurs'),
          ],
        ),
      ),
      body: Column(
        children: [
          ValueListenableBuilder<AppUpdateInfo?>(
            valueListenable: UpdateService.instance.availableUpdate,
            builder: (context, update, _) {
              if (update == null) return const SizedBox.shrink();
              return MaterialBanner(
                leading: const Icon(Icons.system_update),
                content: Text(
                  'Nouvelle version ${update.tagName} disponible sur GitHub',
                ),
                actions: [
                  TextButton(
                    onPressed: () => UpdateService.instance.openReleaseUrl(
                      update.releaseUrl,
                    ),
                    child: const Text('Ouvrir'),
                  ),
                  TextButton(
                    onPressed: UpdateService.instance.clearBanner,
                    child: const Text('Plus tard'),
                  ),
                ],
              );
            },
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                _buildCatalogueTab(),
                TagsExplorerTab(active: _tabs.index == 1),
                GenresExplorerTab(active: _tabs.index == 2),
                ProvidersExplorerTab(active: _tabs.index == 3),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCatalogueTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            controller: _searchController,
            decoration: InputDecoration(
              hintText: 'Rechercher un titre (Entrée = recherche site)…',
              prefixIcon: IconButton(
                icon: _searchingSite
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.search),
                tooltip: 'Rechercher aussi sur tout le site',
                onPressed: _searchingSite ? null : _runUnifiedSearch,
              ),
              isDense: true,
              border: const OutlineInputBorder(),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear),
                      tooltip: 'Effacer',
                      onPressed: _clearUnifiedSearch,
                    ),
            ),
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _runUnifiedSearch(),
            onChanged: (v) => setState(() {
              _query = v;
              _siteResults = null;
              _page = 1;
              _visibleCount = _pageSize;
            }),
          ),
        ),
        if (_query.trim().isNotEmpty && _siteResults == null)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: TextButton.icon(
                onPressed: _searchingSite ? null : _runUnifiedSearch,
                icon: const Icon(Icons.travel_explore, size: 18),
                label: Text('Chercher « ${_query.trim()} » sur tout le site'),
              ),
            ),
          ),
        if (_linkedGenres.isNotEmpty && _siteResults == null)
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: const Text('Tous'),
                    selected: _selectedGenre == null,
                    onSelected: (_) => _selectGenre(null),
                  ),
                ),
                for (final g in _linkedGenres)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(g),
                      selected: _selectedGenre == g,
                      onSelected: (_) =>
                          _selectGenre(_selectedGenre == g ? null : g),
                    ),
                  ),
              ],
            ),
          ),
        if (_catalogProgress != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const LinearProgressIndicator(),
                const SizedBox(height: 4),
                Text(
                  _catalogProgress!,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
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
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Aucune histoire dans le catalogue'),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: () => _loadStories(force: true),
                        icon: const Icon(Icons.download),
                        label: const Text('Récupérer le catalogue du site'),
                      ),
                    ],
                  ),
                )
              : _buildPagedGrid(),
        ),
      ],
    );
  }
}
