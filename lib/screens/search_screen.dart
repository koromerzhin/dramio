import 'package:material_ui/material_ui.dart';

import '../models/story.dart';
import '../services/nartodrama_service.dart';
import 'story_detail_screen.dart';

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

  // Genres
  List<Map<String, String>> _genres = [];
  String? _selectedGenre;
  String? _selectedGenreLabel;
  List<Story> _genreResults = [];
  int _genrePage = 1;
  bool _loadingGenres = false;
  bool _loadingGenreResults = false;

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
    _loadTags();
    _loadGenres();
    _loadProviders();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadTags() async {
    setState(() => _loadingTags = true);
    try {
      final r = await NartodramaService.fetchTags();
      if (mounted) setState(() => _tags = r);
    } finally {
      if (mounted) setState(() => _loadingTags = false);
    }
  }

  Future<void> _loadGenres() async {
    setState(() => _loadingGenres = true);
    try {
      final r = await NartodramaService.fetchGenres();
      if (mounted) setState(() => _genres = r);
    } finally {
      if (mounted) setState(() => _loadingGenres = false);
    }
  }

  Future<void> _loadProviders() async {
    setState(() => _loadingProviders = true);
    try {
      final r = await NartodramaService.fetchProviders();
      if (mounted) setState(() => _providers = r);
    } finally {
      if (mounted) setState(() => _loadingProviders = false);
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

  Future<void> _openTag(String slug, String label) async {
    setState(() {
      _selectedTag = slug;
      _selectedTagLabel = label;
      _tagResults = [];
      _tagPage = 1;
      _loadingTagResults = true;
    });
    try {
      final r = await NartodramaService.fetchByTag(slug, page: 1);
      if (mounted) setState(() => _tagResults = r);
    } finally {
      if (mounted) setState(() => _loadingTagResults = false);
    }
  }

  Future<void> _loadMoreTag() async {
    if (_selectedTag == null) return;
    setState(() => _loadingTagResults = true);
    try {
      final r = await NartodramaService.fetchByTag(_selectedTag!, page: _tagPage + 1);
      if (mounted && r.isNotEmpty) {
        setState(() {
          _tagResults = [..._tagResults, ...r];
          _tagPage++;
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
      _loadingGenreResults = true;
    });
    try {
      final r = await NartodramaService.fetchByGenre(slug, page: 1);
      if (mounted) setState(() => _genreResults = r);
    } finally {
      if (mounted) setState(() => _loadingGenreResults = false);
    }
  }

  Future<void> _loadMoreGenre() async {
    if (_selectedGenre == null) return;
    setState(() => _loadingGenreResults = true);
    try {
      final r = await NartodramaService.fetchByGenre(_selectedGenre!, page: _genrePage + 1);
      if (mounted && r.isNotEmpty) {
        setState(() {
          _genreResults = [..._genreResults, ...r];
          _genrePage++;
        });
      }
    } finally {
      if (mounted) setState(() => _loadingGenreResults = false);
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
      if (mounted) setState(() => _sections = r);
    } finally {
      if (mounted) setState(() => _loadingSections = false);
    }
  }

  Widget _storyTile(Story s) {
    return Card(
      child: ListTile(
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.network(
            s.imageUrl,
            width: 56,
            height: 80,
            fit: BoxFit.cover,
            errorBuilder: (c, e, st) => const SizedBox(width: 56, height: 80, child: Icon(Icons.broken_image_outlined)),
          ),
        ),
        title: Text(s.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: s.tags.isEmpty ? null : Wrap(spacing: 4, runSpacing: 4, children: s.tags.map((t) => Chip(label: Text(t, style: const TextStyle(fontSize: 11)), visualDensity: VisualDensity.compact, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap)).toList()),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoryDetailScreen(story: s))),
      ),
    );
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
          child: ListView.builder(
            itemCount: _searchResults.length,
            itemBuilder: (ctx, i) => _storyTile(_searchResults[i]),
          ),
        ),
      ],
    );
  }

  Widget _buildTagsTab() {
    if (_selectedTag != null) {
      return Column(
        children: [
          ListTile(
            leading: const Icon(Icons.arrow_back),
            title: Text(_selectedTagLabel ?? _selectedTag!),
            onTap: () => setState(() => _selectedTag = null),
          ),
          if (_loadingTagResults) const LinearProgressIndicator(),
          Expanded(
            child: ListView.builder(
              itemCount: _tagResults.length + 1,
              itemBuilder: (ctx, i) {
                if (i == _tagResults.length) {
                  return Center(
                    child: TextButton(
                      onPressed: _loadingTagResults ? null : _loadMoreTag,
                      child: const Text('Charger plus'),
                    ),
                  );
                }
                return _storyTile(_tagResults[i]);
              },
            ),
          ),
        ],
      );
    }
    if (_loadingTags) return const Center(child: CircularProgressIndicator());
    return ListView.builder(
      itemCount: _tags.length,
      itemBuilder: (ctx, i) {
        final t = _tags[i];
        return ListTile(
          title: Text(t['label']!),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _openTag(t['slug']!, t['label']!),
        );
      },
    );
  }

  Widget _buildGenresTab() {
    if (_selectedGenre != null) {
      return Column(
        children: [
          ListTile(
            leading: const Icon(Icons.arrow_back),
            title: Text(_selectedGenreLabel ?? _selectedGenre!),
            onTap: () => setState(() => _selectedGenre = null),
          ),
          if (_loadingGenreResults) const LinearProgressIndicator(),
          Expanded(
            child: ListView.builder(
              itemCount: _genreResults.length + 1,
              itemBuilder: (ctx, i) {
                if (i == _genreResults.length) {
                  return Center(
                    child: TextButton(
                      onPressed: _loadingGenreResults ? null : _loadMoreGenre,
                      child: const Text('Charger plus'),
                    ),
                  );
                }
                return _storyTile(_genreResults[i]);
              },
            ),
          ),
        ],
      );
    }
    if (_loadingGenres) return const Center(child: CircularProgressIndicator());
    return ListView.builder(
      itemCount: _genres.length,
      itemBuilder: (ctx, i) {
        final g = _genres[i];
        return ListTile(
          title: Text(g['label']!),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _openGenre(g['slug']!, g['label']!),
        );
      },
    );
  }

  Widget _buildProvidersTab() {
    if (_selectedProvider != null) {
      return Column(
        children: [
          ListTile(
            leading: const Icon(Icons.arrow_back),
            title: Text(_selectedProviderLabel ?? _selectedProvider!),
            onTap: () => setState(() {
              _selectedProvider = null;
              _sections = [];
            }),
          ),
          if (_loadingSections) const LinearProgressIndicator(),
          Expanded(
            child: _sections.isEmpty
                ? const Center(child: Text('Aucun résultat'))
                : DefaultTabController(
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
                              return ListView.builder(
                                itemCount: s.items.length,
                                itemBuilder: (ctx, i) => _storyTile(s.items[i]),
                              );
                            }).toList(),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      );
    }
    if (_loadingProviders) return const Center(child: CircularProgressIndicator());
    return ListView.builder(
      itemCount: _providers.length,
      itemBuilder: (ctx, i) {
        final p = _providers[i];
        return ListTile(
          title: Text(p['label']!),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _openProvider(p['key']!, p['label']!),
        );
      },
    );
  }
}
