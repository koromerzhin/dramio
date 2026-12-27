import 'package:material_ui/material_ui.dart';

import '../models/episode.dart';
import 'player_screen.dart';

class EpisodesScreen extends StatelessWidget {
  const EpisodesScreen({super.key, required this.seriesUrl, required this.episodes});

  final String seriesUrl;
  final List<Episode> episodes;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Épisodes (${episodes.length})')),
      body: episodes.isEmpty
          ? const Center(child: Text('Aucun épisode trouvé'))
          : ListView.builder(
              itemCount: episodes.length,
              itemBuilder: (ctx, i) {
                final ep = episodes[i];
                return ListTile(
                  leading: CircleAvatar(child: Text('${ep.number}')),
                  title: Text(ep.title),
                  trailing: const Icon(Icons.play_arrow),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => PlayerScreen(episode: ep, playlist: episodes, seriesUrl: seriesUrl),
                    ),
                  ),
                );
              },
            ),
    );
  }
}