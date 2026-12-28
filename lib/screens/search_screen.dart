import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/story.dart';
import '../services/nartodrama_service.dart';
import '../services/favorites_service.dart';
import '../services/notification_service.dart';
import '../widgets/story_card.dart';
import '../services/story_navigation.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  // Recherche
  final _searchCtrl = TextEditingController();
  List<Story> _searchResults = [];
  bool _searching = false;

  // Tags
  List<Map<String, String>> _tags = [];
  String? _selectedTag;
  String? _selectedTagLabel;
  List<Story> _tagResults = [];
  int _tagPage = 1;
  bool _loadingTags = false;
  bool _loadingTagResults = false;
  bool _hasMoreTag = true;
  final _tagScroll = ScrollController();

  // Genres
  List<Map<String, String>> _genres = [];
  String? _selectedGenre;
  String? _selectedGenreLabel;
  List<Story> _genreResults = [];
  int _genrePage = 1;
  bool _loadingGenres = false;
  bool _loadingGenreResults = false;
  bool _hasMoreGenre = true;
  final _genreScroll = ScrollController();

  // Fournisseurs
  List<Map<String, String>> _providers = [];
  String? _selectedProvider;
  String? _selectedProviderLabel;
  List<({String key, String label, List<Story> items})> _sections = [];
  bool _loadingProviders = false;
  bool _loadingSections = false;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    _tagScroll.addListener(_onTagScroll);
    _genreScroll.addListener(_onGenreScroll);
    _loadTags();
    _loadGenres();
    _loadProviders();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _searchCtrl.dispose();
    _tagScroll.dispose();
    _genreScroll.dispose();
    super.dispose();
  }

  Future<void> _loadTags({bool silent = false}) async {
    if (!silent) setState(() => _loadingTags = true);
    try {
      final r = await NartodramaService.fetchTags();
      r.sort((a, b) => (a['label'] ?? '').toLowerCase().compareTo((b['label'] ?? '').toLowerCase()));
      if (mounted) setState(() => _tags = r);
    } catch (e) {
      debugPrint('tags load failed: $e');
    } finally {
      if (mounted && !silent) setState(() => _loadingTags = false);
    }
  }

  Future<void> _loadGenres({bool silent = false}) async {
    if (!silent) setState(() => _loadingGenres = true);
    try {
      final r = await NartodramaService.fetchGenres();
      r.sort((a, b) => (a['label'] ?? '').toLowerCase().compareTo((b['label'] ?? '').toLowerCase()));
      if (mounted) setState(() => _genres = r);
    } catch (e) {
      debugPrint('genres load failed: $e');
    } finally {
      if (mounted && !silent) setState(() => _loadingGenres = false);
    }
  }

  Future<void> _loadProviders({bool silent = false}) async {
    if (!silent) setState(() => _loadingProviders = true);
    try {
      final r = await NartodramaService.fetchProviders();
      if (mounted) setState(() => _providers = r);
    } catch (e) {
      debugPrint('providers load failed: $e');
    } finally {
      if (mounted && !silent) setState(() => _loadingProviders = false);
    }
  }

  Future<void> _doSearch() async {
    final q = _searchCtrl.text.trim();
    if (q.isEmpty) return;
    setState(() => _searching = true);
    try {
      final r = await NartodramaService.searchStories(q);
      if (mounted) setState(() => _searchResults = r);
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _onTagScroll() {
    if (_selectedTag == null || _loadingTagResults || !_hasMoreTag) return;
    if (_tagScroll.hasClients && _tagScroll.position.extentAfter < 300) {
      _loadMoreTag();
    }
  }

  void _onGenreScroll() {
    if (_selectedGenre == null || _loadingGenreResults || !_hasMoreGenre) return;
    if (_genreScroll.hasClients && _genreScroll.position.extentAfter < 300) {
      _loadMoreGenre();
    }
  }

  List<Story> _mergeUnique(List<Story> existing, List<Story> added) {
    final urls = existing.map((s) => s.url).toSet();
    return [...existing, ...added.where((s) => urls.add(s.url))];
  }

  Future<void> _openTag(String slug, String label) async {
    setState(() {
      _selectedTag = slug;
      _selectedTagLabel = label;
      _tagResults = [];
      _tagPage = 1;
      _hasMoreTag = true;
      _loadingTagResults = true;
    });
    try {
      final r = await NartodramaService.fetchByTag(slug, page: 1);
      if (mounted && _selectedTag == slug) {
        setState(() {
          _tagResults = r;
          if (r.isEmpty) _hasMoreTag = false;
        });
      }
    } finally {
      if (mounted && _selectedTag == slug) setState(() => _loadingTagResults = false);
    }
  }

  Future<void> _loadMoreTag() async {
    if (_selectedTag == null || _loadingTagResults || !_hasMoreTag) return;
    setState(() => _loadingTagResults = true);
    try {
      final r = await NartodramaService.fetchByTag(_selectedTag!, page: _tagPage + 1);
      if (mounted) {
        setState(() {
          if (r.isEmpty) {
            _hasMoreTag = false;
          } else {
            _tagResults = _mergeUnique(_tagResults, r);
            _tagPage++;
          }
        });
      }
    } finally {
      if (mounted) setState(() => _loadingTagResults = false);
    }
  }

  Future<void> _openGenre(String slug, String label) async {
    setState(() {
      _selectedGenre = slug;
      _selectedGenreLabel = label;
      _genreResults = [];
      _genrePage = 1;
      _hasMoreGenre = true;
      _loadingGenreResults = true;
    });
    try {
      final r = await NartodramaService.fetchByGenre(slug, page: 1);
      if (mounted && _selectedGenre == slug) {
        setState(() {
          _genreResults = r;
          if (r.isEmpty) _hasMoreGenre = false;
        });
      }
    } finally {
      if (mounted && _selectedGenre == slug) setState(() => _loadingGenreResults = false);
    }
  }

  Future<void> _loadMoreGenre() async {
    if (_selectedGenre == null || _loadingGenreResults || !_hasMoreGenre) return;
    setState(() => _loadingGenreResults = true);
    try {
      final r = await NartodramaService.fetchByGenre(_selectedGenre!, page: _genrePage + 1);
      if (mounted) {
        setState(() {
          if (r.isEmpty) {
            _hasMoreGenre = false;
          } else {
            _genreResults = _mergeUnique(_genreResults, r);
            _genrePage++;
          }
        });
      }
    } finally {
      if (mounted) setState(() => _loadingGenreResults = false);
    }
  }

  Future<void> _toggleFavorite(Story story) async {
    await HapticFeedback.mediumImpact();
    final fav = !story.isFavorite;
    if (fav) {
      await FavoritesService.add(story);
    } else {
      await FavoritesService.remove(story.url);
    }
    if (!mounted) return;
    setState(() {
      _tagResults = _tagResults.map((s) => s.url == story.url ? s.copyWith(isFavorite: fav) : s).toList();
      _genreResults = _genreResults.map((s) => s.url == story.url ? s.copyWith(isFavorite: fav) : s).toList();
      _searchResults = _searchResults.map((s) => s.url == story.url ? s.copyWith(isFavorite: fav) : s).toList();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(fav ? '${story.title} ajouté aux favoris · récupération des épisodes…' : 'Retiré des favoris')),
    );
    if (fav) {
      unawaited(FavoritesService.fetchAndStoreEpisodes(story).then((n) {
        NotificationService.show(
          title: 'Favori prêt : ${story.title}',
          body: n > 0 ? '$n épisodes récupérés.' : 'Les données des épisodes n’ont pas pu être récupérées pour le moment.',
        );
      }));
    }
  }

  Future<void> _openProvider(String key, String label) async {
    setState(() {
      _selectedProvider = key;
      _selectedProviderLabel = label;
      _sections = [];
      _loadingSections = true;
    });
    try {
      final r = await NartodramaService.fetchProviderSections(key);
      if (mounted && _selectedProvider == key) setState(() => _sections = r);
    } catch (e) {
      debugPrint('sections load failed: $e');
    } finally {
      if (mounted && _selectedProvider == key) setState(() => _loadingSections = false);
    }
  }

  void _closeProvider() {
    setState(() {
      _selectedProvider = null;
      _selectedProviderLabel = null;
      _sections = [];
    });
  }

  Future<void> _refreshSections() async {
    final key = _selectedProvider;
    if (key == null) return;
    try {
      final r = await NartodramaService.fetchProviderSections(key);
      if (mounted && _selectedProvider == key) setState(() => _sections = r);
    } catch (e) {
      debugPrint('sections refresh failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Recherche')),
      body: Column(
        children: [
          TabBar(
            controller: _tabs,
            tabs: const [
              Tab(text: 'Recherche'),
              Tab(text: 'Tags'),
              Tab(text: 'Genres'),
              Tab(text: 'Fournisseurs'),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                _buildSearchTab(),
                _buildTagsTab(),
                _buildGenresTab(),
                _buildProvidersTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  decoration: const InputDecoration(hintText: 'Rechercher...', border: OutlineInputBorder()),
                  onSubmitted: (_) => _doSearch(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(onPressed: _searching ? null : _doSearch, child: const Icon(Icons.search)),
            ],
          ),
        ),
        if (_searching) const LinearProgressIndicator(),
        Expanded(
          child: _searchResults.isEmpty
              ? const Center(child: Text('Aucun résultat'))
              : StoryGrid(
                  stories: _searchResults,
                  onTap: (i) => selectedStoryNotifier.value = _searchResults[i],
                ),
        ),
      ],
    );
  }

  Widget _buildTagsTab() {
    if (_selectedTag != null) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) setState(() => _selectedTag = null);
        },
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.arrow_back),
              title: Text(_selectedTagLabel ?? _selectedTag!),
              subtitle: const Text('Tirez pour rafraîchir · appui long favori · glissez pour charger plus'),
              onTap: () => setState(() => _selectedTag = null),
            ),
            if (_loadingTagResults) const LinearProgressIndicator(),
            Expanded(
              child: Column(
                children: [
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: () => _openTag(_selectedTag!, _selectedTagLabel ?? _selectedTag!),
                      child: _tagResults.isEmpty
                          ? ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              children: const [SizedBox(height: 200), Center(child: Text('Aucun résultat'))],
                            )
                          : StoryGrid(
                              stories: _tagResults,
                              controller: _tagScroll,
                              onTap: (i) => selectedStoryNotifier.value = _tagResults[i],
                              onLongPress: (i) => _toggleFavorite(_tagResults[i]),
                            ),
                    ),
                  ),
                  if (!_hasMoreTag)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text('Tous les résultats sont affichés', style: Theme.of(context).textTheme.bodySmall),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    if (_loadingTags) return const Center(child: CircularProgressIndicator());
    return RefreshIndicator(
      onRefresh: () => _loadTags(silent: true),
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: _tags.length,
        itemBuilder: (ctx, i) {
          final t = _tags[i];
          return ListTile(
            title: Text(t['label']!),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openTag(t['slug']!, t['label']!),
          );
        },
      ),
    );
  }

  Widget _buildGenresTab() {
    if (_selectedGenre != null) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) setState(() => _selectedGenre = null);
        },
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.arrow_back),
              title: Text(_selectedGenreLabel ?? _selectedGenre!),
              subtitle: const Text('Tirez pour rafraîchir · appui long favori · glissez pour charger plus'),
              onTap: () => setState(() => _selectedGenre = null),
            ),
            if (_loadingGenreResults) const LinearProgressIndicator(),
            Expanded(
              child: Column(
                children: [
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: () => _openGenre(_selectedGenre!, _selectedGenreLabel ?? _selectedGenre!),
                      child: _genreResults.isEmpty
                          ? ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              children: const [SizedBox(height: 200), Center(child: Text('Aucun résultat'))],
                            )
                          : StoryGrid(
                              stories: _genreResults,
                              controller: _genreScroll,
                              onTap: (i) => selectedStoryNotifier.value = _genreResults[i],
                              onLongPress: (i) => _toggleFavorite(_genreResults[i]),
                            ),
                    ),
                  ),
                  if (!_hasMoreGenre)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text('Tous les résultats sont affichés', style: Theme.of(context).textTheme.bodySmall),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    if (_loadingGenres) return const Center(child: CircularProgressIndicator());
    return RefreshIndicator(
      onRefresh: () => _loadGenres(silent: true),
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: _genres.length,
        itemBuilder: (ctx, i) {
          final g = _genres[i];
          return ListTile(
            title: Text(g['label']!),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openGenre(g['slug']!, g['label']!),
          );
        },
      ),
    );
  }

  Widget _buildProvidersTab() {
    if (_selectedProvider != null) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) _closeProvider();
        },
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.arrow_back),
              title: Text(_selectedProviderLabel ?? _selectedProvider!),
              onTap: _closeProvider,
            ),
            if (_loadingSections) const LinearProgressIndicator(),
            Expanded(
              child: _sections.isEmpty
                  ? RefreshIndicator(
                      onRefresh: _refreshSections,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          SizedBox(
                            height: 320,
                            child: Center(
                              child: Text(
                                _loadingSections ? 'Chargement…' : 'Aucune section disponible pour ce fournisseur',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  : DefaultTabController(
                      key: ValueKey(_sections.map((e) => e.key).join(',')),
                      length: _sections.length,
                      child: Column(
                        children: [
                          TabBar(
                            isScrollable: true,
                            tabs: _sections.map((s) => Tab(text: s.label)).toList(),
                          ),
                          Expanded(
                            child: TabBarView(
                              children: _sections.map((s) {
                                return _ProviderSectionGrid(
                                  key: ValueKey(s.key),
                                  providerKey: _selectedProvider!,
                                  sectionKey: s.key,
                                  initialItems: s.items,
                                  onToggleFavorite: _toggleFavorite,
                                );
                              }).toList(),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      );
    }
    if (_loadingProviders) return const Center(child: CircularProgressIndicator());
    return RefreshIndicator(
      onRefresh: () => _loadProviders(silent: true),
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: _providers.length,
        itemBuilder: (ctx, i) {
          final p = _providers[i];
          return ListTile(
            title: Text(p['label']!),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openProvider(p['key']!, p['label']!),
          );
        },
      ),
    );
  }
}

class _ProviderSectionGrid extends StatefulWidget {
  const _ProviderSectionGrid({
    super.key,
    required this.providerKey,
    required this.sectionKey,
    required this.initialItems,
    required this.onToggleFavorite,
  });

  final String providerKey;
  final String sectionKey;
  final List<Story> initialItems;
  final Future<void> Function(Story story) onToggleFavorite;

  @override
  State<_ProviderSectionGrid> createState() => _ProviderSectionGridState();
}

class _ProviderSectionGridState extends State<_ProviderSectionGrid> {
  late List<Story> _items;
  final _scroll = ScrollController();
  int _page = 1;
  bool _loading = false;
  bool _hasMore = true;

  @override
  void initState() {
    super.initState();
    _items = List<Story>.from(widget.initialItems);
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_loading || !_hasMore || !_scroll.hasClients) return;
    if (_scroll.position.extentAfter < 300) _loadMore();
  }

  Future<void> _refresh() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final r = await NartodramaService.fetchProviderSections(widget.providerKey, onlyTab: widget.sectionKey, page: 1);
      final items = r.isEmpty ? const <Story>[] : r.first.items;
      if (mounted) {
        setState(() {
          if (items.isNotEmpty) {
            _items = items;
            _page = 1;
            _hasMore = true;
          }
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasMore) return;
    setState(() => _loading = true);
    try {
      final r = await NartodramaService.fetchProviderSections(widget.providerKey, onlyTab: widget.sectionKey, page: _page + 1);
      final fetched = r.isEmpty ? const <Story>[] : r.first.items;
      if (mounted) {
        setState(() {
          final urls = _items.map((s) => s.url).toSet();
          final fresh = fetched.where((s) => urls.add(s.url)).toList();
          if (fetched.isEmpty || fresh.isEmpty) {
            _hasMore = false;
          } else {
            _items = [..._items, ...fresh];
            _page++;
          }
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _handleLongPress(int i) async {
    final s = _items[i];
    setState(() {
      _items = _items.map((e) => e.url == s.url ? e.copyWith(isFavorite: !s.isFavorite) : e).toList();
    });
    await widget.onToggleFavorite(s);
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _refresh,
      child: Column(
        children: [
          Expanded(
            child: StoryGrid(
              stories: _items,
              controller: _scroll,
              onTap: (i) => selectedStoryNotifier.value = _items[i],
              onLongPress: _handleLongPress,
            ),
          ),
          if (_loading)
            const LinearProgressIndicator()
          else if (!_hasMore)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text('Tous les résultats sont affichés', style: Theme.of(context).textTheme.bodySmall),
            ),
        ],
      ),
    );
  }
}
