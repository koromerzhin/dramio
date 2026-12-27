import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models/episode.dart';
import '../services/watched_service.dart';
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.episode, required this.playlist});

  final Episode episode;
  final List<Episode> playlist;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player _player;
  late final VideoController _controller;
  late int _index;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _index = widget.playlist.indexWhere((e) => e.number == widget.episode.number);
    if (_index < 0) _index = 0;
    _player = Player();
    _controller = VideoController(_player);
    WatchedService.markWatched(widget.episode.url);
    _openCurrent();  }

  Episode get _current => widget.playlist[_index];

  Future<void> _openCurrent() async {
    setState(() => _loading = true);
    try {
      await _player.open(Media(_current.url));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _prev() {
    if (_index > 0) {
      setState(() => _index--);
      _openCurrent();
    }
  }

  void _next() {
    if (_index < widget.playlist.length - 1) {
      setState(() => _index++);
      _openCurrent();
    }
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_current.title)),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                Center(child: Video(controller: _controller, fill: Colors.black)),
                if (_loading)
                  const Center(child: CircularProgressIndicator()),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  icon: const Icon(Icons.skip_previous),
                  onPressed: _index > 0 ? _prev : null,
                ),
                IconButton(
                  icon: const Icon(Icons.skip_next),
                  onPressed: _index < widget.playlist.length - 1 ? _next : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}