import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/nartodrama_service.dart';
import 'episodes_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _controller = TextEditingController();
  bool _loading = false;
  String? _error;
  List<String> _recent = [];

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  Future<void> _loadRecent() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() => _recent = prefs.getStringList('recent_urls') ?? []);
  }

  Future<void> _saveRecent(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final list = [url, ..._recent.where((u) => u != url)].take(10).toList();
    await prefs.setStringList('recent_urls', list);
    setState(() => _recent = list);
  }

  Future<void> _fetch() async {
    final url = _controller.text.trim();
    if (url.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final episodes = await NartodramaService.extract(url);
      if (!mounted) return;
      await _saveRecent(url);
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => EpisodesScreen(seriesUrl: url, episodes: episodes),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('ShowDrama')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _controller,
              decoration: const InputDecoration(
                labelText: 'URL de série nartodrama.com',
                hintText: 'https://nartodrama.com/detail/watch/mon-drama',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (_) => _fetch(),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _loading ? null : _fetch,
              child: _loading
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Récupérer les épisodes'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: Colors.red)),
            ],
            if (_recent.isNotEmpty) ...[
              const SizedBox(height: 24),
              const Text('Récents', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Expanded(
                child: ListView.builder(
                  itemCount: _recent.length,
                  itemBuilder: (ctx, i) => ListTile(
                    title: Text(_recent[i], maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () {
                      _controller.text = _recent[i];
                      _fetch();
                    },
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}