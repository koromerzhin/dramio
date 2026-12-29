import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../models/episode.dart';
import '../models/story.dart';
import 'player_screen.dart';

/// Onglet M3U : liste les fichiers .m3u exportés dans le dossier Documents
/// et permet de lire directement leurs liens dans le lecteur intégré.
class M3uScreen extends StatefulWidget {
  const M3uScreen({super.key});

  @override
  State<M3uScreen> createState() => _M3uScreenState();
}

class _M3uScreenState extends State<M3uScreen> {
  List<File> _files = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final dir = await getApplicationDocumentsDirectory();
    final files =
        dir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.toLowerCase().endsWith('.m3u'))
            .toList()
          ..sort(
            (a, b) => b.statSync().modified.compareTo(a.statSync().modified),
          );
    if (!mounted) return;
    setState(() {
      _files = files;
      _loading = false;
    });
  }

  Future<void> _deleteFile(File file) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Supprimer ${file.uri.pathSegments.last} ?'),
        content: const Text('Le fichier M3U sera effacé du stockage.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await file.delete().catchError((_) => file);
      await _load(silent: true);
    }
  }

  List<Episode> _parseM3u(String content) {
    final lines = content.split(RegExp(r'\r?\n'));
    final episodes = <Episode>[];
    String? pendingTitle;
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXTINF:')) {
        final idx = line.lastIndexOf(',');
        pendingTitle = idx >= 0 ? line.substring(idx + 1).trim() : null;
      } else if (!line.startsWith('#')) {
        final match = RegExp(r'Épisode\s+(\d+)').firstMatch(pendingTitle ?? '');
        final num = match != null
            ? int.tryParse(match.group(1)!)
            : episodes.length + 1;
        episodes.add(
          Episode(
            number: num ?? (episodes.length + 1),
            url: line,
            customTitle: pendingTitle,
          ),
        );
        pendingTitle = null;
      }
    }
    return episodes;
  }

  Future<void> _openPlaylist(File file) async {
    final content = await file.readAsString();
    if (!mounted) return;
    final episodes = _parseM3u(content);
    if (episodes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Aucune URL trouvée dans ce fichier M3U')),
      );
      return;
    }
    final story = Story(
      title: file.uri.pathSegments.last.replaceAll('.m3u', ''),
      imageUrl: '',
      url: file.path,
      episodeCount: episodes.length,
    );
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _M3uPlaylistScreen(story: story, episodes: episodes),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Listes M3U')),
      body: RefreshIndicator(
        onRefresh: () => _load(silent: true),
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _files.isEmpty
            ? ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [
                  SizedBox(height: 180),
                  Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 32),
                      child: Text(
                        'Aucune liste M3U pour l’instant.\nLes exports M3U (fiche histoire, bouton M3U) apparaîtront ici.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ],
              )
            : ListView.separated(
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: _files.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (ctx, i) {
                  final f = _files[i];
                  return ListTile(
                    leading: const Icon(Icons.playlist_play),
                    title: Text(f.uri.pathSegments.last),
                    subtitle: Text(
                      '${f.statSync().size ~/ 1024} Ko · touchez pour lire sans pub',
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: 'Supprimer',
                      onPressed: () => _deleteFile(f),
                    ),
                    onTap: () => _openPlaylist(f),
                  );
                },
              ),
      ),
    );
  }
}

class _M3uPlaylistScreen extends StatelessWidget {
  const _M3uPlaylistScreen({required this.story, required this.episodes});

  final Story story;
  final List<Episode> episodes;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(story.title)),
      body: ListView.separated(
        itemCount: episodes.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (ctx, i) {
          final ep = episodes[i];
          return ListTile(
            leading: CircleAvatar(child: Text('${ep.number}')),
            title: Row(
              children: [
                Flexible(
                  child: Text(ep.title, overflow: TextOverflow.ellipsis),
                ),
                if (ep.isDubbed)
                  Tooltip(
                    message: 'Traduction vocale (doublage)',
                    child: const Padding(
                      padding: EdgeInsets.only(left: 6),
                      child: Icon(
                        Icons.record_voice_over,
                        size: 18,
                        color: Colors.teal,
                      ),
                    ),
                  ),
              ],
            ),
            subtitle: Text(
              ep.url,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.play_arrow),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => PlayerScreen(
                  episode: ep,
                  playlist: episodes,
                  isDubbed: ep.isDubbed,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
