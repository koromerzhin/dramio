import 'package:material_ui/material_ui.dart';

import '../models/episode.dart';
import '../services/offline_download_service.dart';
import 'player_screen.dart';

class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key});

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  List<DownloadedEntry> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
    OfflineDownloadService.changeNotifier.addListener(_load);
  }

  @override
  void dispose() {
    OfflineDownloadService.changeNotifier.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final list = await OfflineDownloadService.instance.listAll();
    if (mounted) {
      setState(() {
        _items = list;
        _loading = false;
      });
    }
  }

  String _sizeLabel(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} Ko';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} Mo';
  }

  Future<void> _play(DownloadedEntry entry) async {
    final storyUrl = entry.storyUrl;
    final all = await OfflineDownloadService.instance.downloadedForStory(storyUrl);
    final playlist = (all.keys.toList()..sort()).map((n) => Episode(number: n, url: '')).toList();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          episode: Episode(number: entry.number, url: ''),
          playlist: playlist,
          seriesUrl: storyUrl,
          episodeCount: null,
        ),
      ),
    );
  }

  Future<void> _delete(DownloadedEntry entry) async {
    await OfflineDownloadService.instance.delete(entry.storyUrl, entry.number);
  }

  @override
  Widget build(BuildContext context) {
    final total = _items.fold<int>(0, (s, e) => s + e.sizeBytes);
    return Scaffold(
      appBar: AppBar(title: Text('Téléchargements${_items.isEmpty ? '' : ' (${_sizeLabel(total)})'}')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _items.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: const [
                      SizedBox(height: 120),
                      Center(child: Text('Aucun épisode téléchargé pour le moment.')),
                    ],
                  )
                : ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    itemCount: _items.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (ctx, i) {
                      final e = _items[i];
                      return ListTile(
                        leading: CircleAvatar(child: Text('${e.number}')),
                        title: Text(e.storyTitle ?? e.storyUrl, maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: Text('Épisode ${e.number} ${_sizeLabel(e.sizeBytes).isNotEmpty ? '· ${_sizeLabel(e.sizeBytes)}' : ''}'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(icon: const Icon(Icons.play_arrow), onPressed: () => _play(e)),
                            IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => _delete(e)),
                          ],
                        ),
                        onTap: () => _play(e),
                      );
                    },
                  ),
      ),
    );
  }
}
