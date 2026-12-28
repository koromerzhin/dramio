import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models/episode.dart';
import '../services/app_settings.dart';
import '../services/progress_service.dart';
import '../services/watched_service.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.episode, required this.playlist, this.seriesUrl});

  final Episode episode;
  final List<Episode> playlist;
  final String? seriesUrl;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player _player;
  late final VideoController _controller;
  late int _index;
  bool _loading = false;
  StreamSubscription<Tracks>? _tracksSub;

  @override
  void initState() {
    super.initState();
    _index = widget.playlist.indexWhere((e) => e.number == widget.episode.number);
    if (_index < 0) _index = 0;
    _player = Player();
    _controller = VideoController(_player);
    WatchedService.markWatched(widget.episode.url);
    _openCurrent();
  }

  Episode get _current => widget.playlist[_index];

  void _listenForDefaults() {
    _tracksSub?.cancel();
    _tracksSub = _player.stream.tracks.listen((tracks) {
      final settings = AppSettings.instance;
      final videos = tracks.video.where((t) => t.id != 'no').toList();
      if (videos.isNotEmpty) {
        final mode = settings.preferredQuality.value;
        VideoTrack? pick;
        if (mode == 'hd') {
          final hd = videos.where((v) => (v.h ?? 0) >= 720).toList();
          final pool = hd.isNotEmpty ? hd : videos;
          pool.sort((a, b) => (b.h ?? 0).compareTo(a.h ?? 0));
          pick = pool.first;
        } else if (mode == 'sd') {
          final sd = videos.where((v) => (v.h ?? 9999) <= 480).toList();
          final pool = sd.isNotEmpty ? sd : videos;
          pool.sort((a, b) => (b.h ?? 0).compareTo(a.h ?? 0));
          pick = pool.first;
        }
        if (pick != null && pick != _player.state.track.video) {
          _player.setVideoTrack(pick);
        }
      }
      final subMode = settings.subtitleMode.value;
      if (subMode == 'off') {
        if (_player.state.track.subtitle.id != 'no') _player.setSubtitleTrack(SubtitleTrack.no());
      } else if (subMode == 'fr' || subMode == 'en') {
        SubtitleTrack? match;
        for (final t in tracks.subtitle) {
          final lang = (t.language ?? '').toLowerCase();
          final title = (t.title ?? '').toLowerCase();
          if (lang.startsWith(subMode) || title.startsWith(subMode)) {
            match = t;
            break;
          }
        }
        if (match != null) _player.setSubtitleTrack(match);
      }
      _tracksSub?.cancel();
      _tracksSub = null;
    });
  }

  Future<void> _openCurrent() async {
    setState(() => _loading = true);
    _listenForDefaults();
    try {
      await _player.open(Media(_current.url));
      if (widget.seriesUrl != null) {
        final p = await ProgressService.load(widget.seriesUrl!);
        if (p != null && p['episode'] == _current.number && (p['position'] ?? 0) > 0) {
          await _player.seek(Duration(seconds: p['position']!));
        }
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openTrackPicker() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => StreamBuilder<Tracks>(
        stream: _player.stream.tracks,
        initialData: _player.state.tracks,
        builder: (c, snap) {
          final tracks = snap.data ?? const Tracks();
          final current = _player.state.track;
          return SafeArea(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text('Piste vidéo', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                  ListTile(
                    dense: true,
                    title: const Text('Automatique'),
                    trailing: current.video.id == 'no' ? const Icon(Icons.check, size: 18) : null,
                    onTap: () {
                      _player.setVideoTrack(VideoTrack.no());
                      Navigator.pop(ctx);
                    },
                  ),
                  ...tracks.video.where((v) => v.id != 'no').map(
                        (v) => ListTile(
                          dense: true,
                          title: Text(v.title ?? (v.h != null ? '${v.h}p' : 'Vidéo ${v.id}')),
                          subtitle: v.h != null ? Text('${v.w ?? '?'}×${v.h}') : null,
                          trailing: current.video.id == v.id ? const Icon(Icons.check, size: 18) : null,
                          onTap: () {
                            _player.setVideoTrack(v);
                            Navigator.pop(ctx);
                          },
                        ),
                      ),
                  const Divider(),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Text('Sous-titres', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                  ListTile(
                    dense: true,
                    title: const Text('Désactivés'),
                    trailing: current.subtitle.id == 'no' ? const Icon(Icons.check, size: 18) : null,
                    onTap: () {
                      _player.setSubtitleTrack(SubtitleTrack.no());
                      Navigator.pop(ctx);
                    },
                  ),
                  ...tracks.subtitle.where((s) => s.id != 'no').map(
                        (s) => ListTile(
                          dense: true,
                          title: Text(s.title ?? s.language ?? 'Piste ${s.id}'),
                          trailing: current.subtitle.id == s.id ? const Icon(Icons.check, size: 18) : null,
                          onTap: () {
                            _player.setSubtitleTrack(s);
                            Navigator.pop(ctx);
                          },
                        ),
                      ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _saveProgress() async {
    if (widget.seriesUrl == null) return;
    await ProgressService.save(
      widget.seriesUrl!,
      _current.number,
      _player.state.position.inSeconds,
    );
  }

  void _prev() {
    if (_index > 0) {
      _saveProgress();
      setState(() => _index--);
      _openCurrent();
    }
  }

  void _next() {
    if (_index < widget.playlist.length - 1) {
      _saveProgress();
      setState(() => _index++);
      _openCurrent();
    }
  }

  @override
  void dispose() {
    _tracksSub?.cancel();
    _saveProgress();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_current.title),
        actions: [
          IconButton(
            icon: const Icon(Icons.tune),
            tooltip: 'Qualité et sous-titres',
            onPressed: _openTrackPicker,
          ),
        ],
      ),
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
