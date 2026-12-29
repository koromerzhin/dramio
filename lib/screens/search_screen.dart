import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/story.dart';
import '../services/nartodrama_service.dart';
import '../services/favorites_service.dart';
import '../services/notification_service.dart';
import '../widgets/story_card.dart';
import '../services/story_navigation.dart';

Future<void> toggleStoryFavorite(
  BuildContext context,
  Story story, {
  required ValueChanged<bool> onChanged,
}) async {
  await HapticFeedback.mediumImpact();
  final fav = !story.isFavorite;
  if (fav) {
    await FavoritesService.add(story);
  } else {
    await FavoritesService.remove(story.url);
  }
  onChanged(fav);
  if (!context.mounted) {
    return;
  }
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        fav
            ? '${story.title} ajouté aux favoris · récupération des épisodes…'
            : 'Retiré des favoris',
      ),
    ),
  );
  if (fav) {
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

List<Story> _mergeUnique(List<Story> existing, List<Story> added) {
  final urls = existing.map((s) => s.url).toSet();
  return [...existing, ...added.where((s) => urls.add(s.url))];
}

List<Story> _withFavorite(List<Story> list, String url, bool fav) =>
    list.map((s) => s.url == url ? s.copyWith(isFavorite: fav) : s).toList();

/// Onglet Recherche sur tout le site.
class SearchSiteTab extends StatefulWidget {
  const SearchSiteTab({super.key, this.query});

  final String? query;

  @override
  State<SearchSiteTab> createState() => _SearchSiteTabState();
}

class _SearchSiteTabState extends State<SearchSiteTab> {
  final _searchCtrl = TextEditingController();
  List<Story> _results = [];
  bool _searching = false;
  bool _searched = false;

  @override
  void initState() {
    super.initState();
    final q = widget.query?.trim() ?? '';
    if (q.isNotEmpty) {
      _searchCtrl.text = q;
      _doSearch();
    }
  }

  @override
  void didUpdateWidget(covariant SearchSiteTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    final q = widget.query?.trim() ?? '';
    if (q.isNotEmpty && q != (oldWidget.query?.trim() ?? '')) {
      _searchCtrl.text = q;
      _doSearch();
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _doSearch() async {
    final q = _searchCtrl.text.trim();
    if (q.isEmpty) {
      return;
    }
    setState(() {
      _searching = true;
      _searched = true;
    });
    try {
      final r = await NartodramaService.searchStories(q);
      if (mounted) {
        setState(() => _results = r);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Recherche impossible : $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _searching = false);
      }
    }
  }

  Future<void> _toggleFavorite(Story story) async {
    await toggleStoryFavorite(
      context,
      story,
      onChanged: (fav) {
        if (mounted) {
          setState(() => _results = _withFavorite(_results, story.url, fav));
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: 'Rechercher sur tout le site…',
                    border: const OutlineInputBorder(),
                    suffixIcon: _searchCtrl.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () => setState(() {
                              _searchCtrl.clear();
                              _results = [];
                              _searched = false;
                            }),
                          ),
                  ),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _doSearch(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _searching ? null : _doSearch,
                child: const Icon(Icons.search),
              ),
            ],
          ),
        ),
        if (_searching) const LinearProgressIndicator(),
        Expanded(
          child: _results.isEmpty
              ? Center(
                  child: Text(
                    _searching
                        ? 'Recherche en cours…'
                        : _searched
                        ? 'Aucun résultat'
                        : 'Tapez un titre puis validez pour chercher sur le site',
                  ),
                )
              : StoryGrid(
                  stories: _results,
                  onTap: (i) => selectedStoryNotifier.value = _results[i],
                  onLongPress: (i) => _toggleFavorite(_results[i]),
                ),
        ),
      ],
    );
  }
}

/// Onglet annuaire des Tags.
class TagsExplorerTab extends StatefulWidget {
  const TagsExplorerTab({super.key, this.active = true});

  final bool active;

  @override
  State<TagsExplorerTab> createState() => _TagsExplorerTabState();
}

class _TagsExplorerTabState extends State<TagsExplorerTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  List<Map<String, String>> _tags = [];
  String? _selectedTag;
  String? _selectedTagLabel;
  List<Story> _results = [];
  int _page = 1;
  bool _loadingTags = false;
  bool _loadingResults = false;
  bool _hasMore = true;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadTags();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadTags({bool silent = false}) async {
    if (!silent) {
      setState(() => _loadingTags = true);
    }
    try {
      final r = await NartodramaService.fetchTags();
      r.sort(
        (a, b) => (a['label'] ?? '').toLowerCase().compareTo(
          (b['label'] ?? '').toLowerCase(),
        ),
      );
      if (mounted) {
        setState(() => _tags = r);
      }
    } catch (e) {
      debugPrint('tags load failed: $e');
    } finally {
      if (mounted && !silent) {
        setState(() => _loadingTags = false);
      }
    }
  }

  void _onScroll() {
    if (_selectedTag == null || _loadingResults || !_hasMore) {
      return;
    }
    if (_scroll.hasClients && _scroll.position.extentAfter < 300) {
      _loadMore();
    }
  }

  Future<void> _openTag(String slug, String label) async {
    setState(() {
      _selectedTag = slug;
      _selectedTagLabel = label;
      _results = [];
      _page = 1;
      _hasMore = true;
      _loadingResults = true;
    });
    try {
      final r = await NartodramaService.fetchByTag(slug, page: 1);
      if (mounted && _selectedTag == slug) {
        setState(() {
          _results = r;
          if (r.isEmpty) {
            _hasMore = false;
          }
        });
      }
    } finally {
      if (mounted && _selectedTag == slug) {
        setState(() => _loadingResults = false);
      }
    }
  }

  Future<void> _loadMore() async {
    if (_selectedTag == null || _loadingResults || !_hasMore) {
      return;
    }
    setState(() => _loadingResults = true);
    try {
      final r = await NartodramaService.fetchByTag(
        _selectedTag!,
        page: _page + 1,
      );
      if (mounted) {
        setState(() {
          if (r.isEmpty) {
            _hasMore = false;
          } else {
            _results = _mergeUnique(_results, r);
            _page++;
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() => _loadingResults = false);
      }
    }
  }

  Future<void> _toggleFavorite(Story story) async {
    await toggleStoryFavorite(
      context,
      story,
      onChanged: (fav) {
        if (mounted) {
          setState(() => _results = _withFavorite(_results, story.url, fav));
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final tag = _selectedTag;
    if (tag != null) {
      return PopScope(
        canPop: !widget.active,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop && widget.active) {
            setState(() => _selectedTag = null);
          }
        },
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.arrow_back),
              title: Text(_selectedTagLabel ?? tag),
              subtitle: const Text(
                'Tirez pour rafraîchir · appui long favori · glissez pour charger plus',
              ),
              onTap: () => setState(() => _selectedTag = null),
            ),
            if (_loadingResults) const LinearProgressIndicator(),
            Expanded(
              child: Column(
                children: [
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: () => _openTag(tag, _selectedTagLabel ?? tag),
                      child: _results.isEmpty
                          ? ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              children: const [
                                SizedBox(height: 200),
                                Center(child: Text('Aucun résultat')),
                              ],
                            )
                          : StoryGrid(
                              stories: _results,
                              controller: _scroll,
                              onTap: (i) =>
                                  selectedStoryNotifier.value = _results[i],
                              onLongPress: (i) => _toggleFavorite(_results[i]),
                            ),
                    ),
                  ),
                  if (!_hasMore)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(
                        'Tous les résultats sont affichés',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    if (_loadingTags) {
      return const Center(child: CircularProgressIndicator());
    }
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
}

/// Onglet annuaire des Genres du site.
class GenresExplorerTab extends StatefulWidget {
  const GenresExplorerTab({super.key, this.active = true});

  final bool active;

  @override
  State<GenresExplorerTab> createState() => _GenresExplorerTabState();
}

class _GenresExplorerTabState extends State<GenresExplorerTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  List<Map<String, String>> _genres = [];
  String? _selectedGenre;
  String? _selectedGenreLabel;
  List<Story> _results = [];
  int _page = 1;
  bool _loadingGenres = false;
  bool _loadingResults = false;
  bool _hasMore = true;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadGenres();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadGenres({bool silent = false}) async {
    if (!silent) {
      setState(() => _loadingGenres = true);
    }
    try {
      final r = await NartodramaService.fetchGenres();
      r.sort(
        (a, b) => (a['label'] ?? '').toLowerCase().compareTo(
          (b['label'] ?? '').toLowerCase(),
        ),
      );
      if (mounted) {
        setState(() => _genres = r);
      }
    } catch (e) {
      debugPrint('genres load failed: $e');
    } finally {
      if (mounted && !silent) {
        setState(() => _loadingGenres = false);
      }
    }
  }

  void _onScroll() {
    if (_selectedGenre == null || _loadingResults || !_hasMore) {
      return;
    }
    if (_scroll.hasClients && _scroll.position.extentAfter < 300) {
      _loadMore();
    }
  }

  Future<void> _openGenre(String slug, String label) async {
    setState(() {
      _selectedGenre = slug;
      _selectedGenreLabel = label;
      _results = [];
      _page = 1;
      _hasMore = true;
      _loadingResults = true;
    });
    try {
      final r = await NartodramaService.fetchByGenre(slug, page: 1);
      if (mounted && _selectedGenre == slug) {
        setState(() {
          _results = r;
          if (r.isEmpty) {
            _hasMore = false;
          }
        });
      }
    } finally {
      if (mounted && _selectedGenre == slug) {
        setState(() => _loadingResults = false);
      }
    }
  }

  Future<void> _loadMore() async {
    if (_selectedGenre == null || _loadingResults || !_hasMore) {
      return;
    }
    setState(() => _loadingResults = true);
    try {
      final r = await NartodramaService.fetchByGenre(
        _selectedGenre!,
        page: _page + 1,
      );
      if (mounted) {
        setState(() {
          if (r.isEmpty) {
            _hasMore = false;
          } else {
            _results = _mergeUnique(_results, r);
            _page++;
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() => _loadingResults = false);
      }
    }
  }

  Future<void> _toggleFavorite(Story story) async {
    await toggleStoryFavorite(
      context,
      story,
      onChanged: (fav) {
        if (mounted) {
          setState(() => _results = _withFavorite(_results, story.url, fav));
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final genre = _selectedGenre;
    if (genre != null) {
      return PopScope(
        canPop: !widget.active,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop && widget.active) {
            setState(() => _selectedGenre = null);
          }
        },
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.arrow_back),
              title: Text(_selectedGenreLabel ?? genre),
              subtitle: const Text(
                'Tirez pour rafraîchir · appui long favori · glissez pour charger plus',
              ),
              onTap: () => setState(() => _selectedGenre = null),
            ),
            if (_loadingResults) const LinearProgressIndicator(),
            Expanded(
              child: Column(
                children: [
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: () =>
                          _openGenre(genre, _selectedGenreLabel ?? genre),
                      child: _results.isEmpty
                          ? ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              children: const [
                                SizedBox(height: 200),
                                Center(child: Text('Aucun résultat')),
                              ],
                            )
                          : StoryGrid(
                              stories: _results,
                              controller: _scroll,
                              onTap: (i) =>
                                  selectedStoryNotifier.value = _results[i],
                              onLongPress: (i) => _toggleFavorite(_results[i]),
                            ),
                    ),
                  ),
                  if (!_hasMore)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(
                        'Tous les résultats sont affichés',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    if (_loadingGenres) {
      return const Center(child: CircularProgressIndicator());
    }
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
}

/// Onglet annuaire des Fournisseurs et leurs sections.
class ProvidersExplorerTab extends StatefulWidget {
  const ProvidersExplorerTab({super.key, this.active = true});

  final bool active;

  @override
  State<ProvidersExplorerTab> createState() => _ProvidersExplorerTabState();
}

class _ProvidersExplorerTabState extends State<ProvidersExplorerTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  List<Map<String, String>> _providers = [];
  String? _selectedProvider;
  String? _selectedProviderLabel;
  List<({String key, String label, List<Story> items})> _sections = [];
  bool _loadingProviders = false;
  bool _loadingSections = false;

  @override
  void initState() {
    super.initState();
    _loadProviders();
  }

  Future<void> _loadProviders({bool silent = false}) async {
    if (!silent) {
      setState(() => _loadingProviders = true);
    }
    try {
      final r = await NartodramaService.fetchProviders();
      if (mounted) {
        setState(() => _providers = r);
      }
    } catch (e) {
      debugPrint('providers load failed: $e');
    } finally {
      if (mounted && !silent) {
        setState(() => _loadingProviders = false);
      }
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
      if (mounted && _selectedProvider == key) {
        setState(() => _sections = r);
      }
    } catch (e) {
      debugPrint('sections load failed: $e');
    } finally {
      if (mounted && _selectedProvider == key) {
        setState(() => _loadingSections = false);
      }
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
    if (key == null) {
      return;
    }
    try {
      final r = await NartodramaService.fetchProviderSections(key);
      if (mounted && _selectedProvider == key) {
        setState(() => _sections = r);
      }
    } catch (e) {
      debugPrint('sections refresh failed: $e');
    }
  }

  Future<void> _toggleFavorite(Story story) async {
    await toggleStoryFavorite(context, story, onChanged: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_selectedProvider != null) {
      return PopScope(
        canPop: !widget.active,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop && widget.active) {
            _closeProvider();
          }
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
                            tabs: _sections
                                .map((s) => Tab(text: s.label))
                                .toList(),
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
    if (_loadingProviders) {
      return const Center(child: CircularProgressIndicator());
    }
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
    if (_loading || !_hasMore || !_scroll.hasClients) {
      return;
    }
    if (_scroll.position.extentAfter < 300) {
      _loadMore();
    }
  }

  Future<void> _refresh() async {
    if (_loading) {
      return;
    }
    setState(() => _loading = true);
    try {
      final r = await NartodramaService.fetchProviderSections(
        widget.providerKey,
        onlyTab: widget.sectionKey,
        page: 1,
      );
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
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasMore) {
      return;
    }
    setState(() => _loading = true);
    try {
      final r = await NartodramaService.fetchProviderSections(
        widget.providerKey,
        onlyTab: widget.sectionKey,
        page: _page + 1,
      );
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
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _handleLongPress(int i) async {
    final s = _items[i];
    setState(() {
      _items = _items
          .map(
            (e) => e.url == s.url ? e.copyWith(isFavorite: !s.isFavorite) : e,
          )
          .toList();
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
              child: Text(
                'Tous les résultats sont affichés',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }
}
