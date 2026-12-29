import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:media_kit_video/media_kit_video_controls/media_kit_video_controls.dart'
    as mkv;

import '../models/episode.dart';
import '../services/app_settings.dart';
import '../services/database_service.dart';
import '../services/episode_cache_service.dart';
import '../services/nartodrama_service.dart';
import '../services/offline_download_service.dart';
import '../services/progress_service.dart';
import '../services/watched_service.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.episode,
    required this.playlist,
    this.seriesUrl,
    this.episodeCount,
    this.isDubbed = false,
  });

  final Episode episode;
  final List<Episode> playlist;
  final String? seriesUrl;
  final int? episodeCount;
  final bool isDubbed;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player _player;
  late final VideoController _controller;
  late List<Episode> _playlist;
  late int _index;
  bool _loading = false;
  bool _advancing = false;
  bool _autoPlay = true;
  bool _playingLocal = false;
  bool _errorRetried = false;
  bool _locked = false;
  String? _externalSubUri;
  bool _usingExternalSub = false;
  String? _errorText;
  StreamSubscription<Tracks>? _tracksSub;
  StreamSubscription<bool>? _completedSub;
  StreamSubscription<String>? _errorSub;

  @override
  void initState() {
    super.initState();
    _playlist = _dedupeSort(widget.playlist);
    _index = _playlist.indexWhere((e) => e.number == widget.episode.number);
    if (_index < 0) {
      _playlist = _dedupeSort([..._playlist, widget.episode]);
      _index = _playlist.indexWhere((e) => e.number == widget.episode.number);
    }
    _player = Player();
    _controller = VideoController(_player);
    _completedSub = _player.stream.completed.listen((done) {
      if (done) {
        _markCurrentCompleted();
        if (mounted && _autoPlay && !_advancing) {
          _next(auto: true);
        }
      }
    });
    _playingSub = _player.stream.playing.listen((playing) {
      if (!playing) {
        _saveProgress();
      }
    });
    _progressTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted && !_loading && _player.state.playing) {
        _saveProgress();
      }
    });
    _errorSub = _player.stream.error.listen((_) {
      if (mounted &&
          !_loading &&
          !_errorRetried &&
          widget.seriesUrl != null &&
          !_playingLocal) {
        _retryWithFreshUrl();
      }
    });
    _hydratePlaylistFromDb();
    _openCurrent();
  }

  List<Episode> _dedupeSort(List<Episode> list) {
    final byNum = <int, Episode>{for (final e in list) e.number: e};
    return byNum.values.toList()..sort((a, b) => a.number.compareTo(b.number));
  }

  Future<void> _hydratePlaylistFromDb() async {
    final url = widget.seriesUrl;
    if (url == null) return;
    final cached = await DatabaseService.instance.loadEpisodes(url);
    if (!mounted || cached.isEmpty) return;
    final currentNumber = _current.number;
    setState(() {
      _playlist = _dedupeSort([...cached, ..._playlist]);
      _index = _playlist.indexWhere((e) => e.number == currentNumber);
    });
  }

  void _mergeEpisode(Episode ep) {
    if (!mounted) return;
    setState(() {
      _playlist = _dedupeSort([
        ..._playlist.where((e) => e.number != ep.number),
        ep,
      ]);
      _index = _playlist.indexWhere((e) => e.number == ep.number);
    });
  }

  Episode get _current => _playlist[_index];

  bool get _hasNext =>
      _index < _playlist.length - 1 ||
      (widget.seriesUrl != null &&
          (widget.episodeCount == null ||
              _current.number < widget.episodeCount!));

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
        if (_player.state.track.subtitle.id != 'no') {
          _player.setSubtitleTrack(SubtitleTrack.no());
        }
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
        if (match != null) {
          _player.setSubtitleTrack(match);
        } else if (_externalSubUri != null) {
          _applyExternalSubtitle();
        }
      } else if (subMode != 'off' && _externalSubUri != null) {
        _applyExternalSubtitle();
      }
      _tracksSub?.cancel();
      _tracksSub = null;
    });
  }

  Future<void> _openCurrent() async {
    final ep = _current;
    _completedCurrent = false;
    setState(() {
      _loading = true;
      _errorText = null;
      _errorRetried = false;
    });
    _listenForDefaults();
    final seriesUrl = widget.seriesUrl;
    final localPath = seriesUrl != null
        ? await OfflineDownloadService.instance.localFileFor(
            seriesUrl,
            ep.number,
          )
        : null;
    _playingLocal = localPath != null;
    String? subUri;
    if (seriesUrl != null) {
      final localSub = await OfflineDownloadService.instance
          .localSubtitleFileFor(seriesUrl, ep.number);
      if (localSub != null) {
        subUri = Uri.file(localSub).toString();
      }
    }
    subUri ??= normalizeSubtitleUrl(ep.subtitleUrl);
    _externalSubUri = subUri;
    try {
      if (seriesUrl != null && ep.url.isNotEmpty) {
        if (localPath == null) {
          await EpisodeCacheService.saveOne(seriesUrl, ep);
        }
      }
      await _player.open(
        Media(localPath != null ? 'file://$localPath' : ep.url),
      );
      await _applyExternalSubtitle();
      if (seriesUrl != null) {
        final posSec = await ProgressService.loadEpisode(seriesUrl, ep.number);
        if (mounted && posSec > 5) {
          await _player.seek(Duration(seconds: posSec));
        }
      }
    } catch (_) {
      if (!mounted) return;
      if (localPath != null && ep.url.isNotEmpty) {
        try {
          await _player.open(Media(ep.url));
          await _applyExternalSubtitle();
          return;
        } catch (_) {}
      }
      if (widget.seriesUrl != null && localPath == null) {
        await _retryWithFreshUrl();
      } else {
        setState(() => _errorText = 'Impossible de lire cet épisode.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _externalSubUriAppliedManually() async {
    final uri = _externalSubUri;
    if (uri == null) return;
    try {
      await _player.setSubtitleTrack(
        SubtitleTrack.uri(uri, title: 'Sous-titres du site'),
      );
      if (mounted) setState(() => _usingExternalSub = true);
    } catch (_) {}
  }

  Future<void> _applyExternalSubtitle() async {
    final uri = _externalSubUri;
    if (uri == null ||
        AppSettings.instance.subtitleMode.value == 'off' ||
        !mounted) {
      return;
    }
    try {
      await _player.setSubtitleTrack(
        SubtitleTrack.uri(uri, title: 'Sous-titres du site'),
      );
      if (mounted) setState(() => _usingExternalSub = true);
    } catch (_) {}
  }

  Widget _buildPlayerControls(VideoState state) {
    if (_locked) {
      return Stack(
        children: [
          Positioned(
            top: 8,
            right: 8,
            child: SafeArea(
              child: Material(
                color: Colors.black54,
                shape: const CircleBorder(),
                child: IconButton(
                  icon: const Icon(Icons.lock_open, color: Colors.white),
                  tooltip: 'Déverrouiller le lecteur',
                  onPressed: () => setState(() => _locked = false),
                ),
              ),
            ),
          ),
        ],
      );
    }
    final theme = mkv.MaterialVideoControlsThemeData(
      volumeGesture: true,
      brightnessGesture: true,
      seekGesture: true,
      seekOnDoubleTap: true,
      seekOnDoubleTapEnabledWhileControlsVisible: true,
      seekOnDoubleTapBackwardDuration: const Duration(seconds: 10),
      seekOnDoubleTapForwardDuration: const Duration(seconds: 10),
      topButtonBar: [
        IconButton(
          icon: const Icon(Icons.lock_outline, color: Colors.white),
          tooltip: 'Verrouiller les commandes',
          onPressed: () => setState(() => _locked = true),
        ),
        const Spacer(),
      ],
    );
    return mkv.MaterialVideoControlsTheme(
      normal: theme,
      fullscreen: theme,
      child: mkv.MaterialVideoControls(state),
    );
  }

  Future<void> _retryWithFreshUrl() async {
    final url = widget.seriesUrl;
    if (url == null || _errorRetried) return;
    _errorRetried = true;
    final number = _current.number;
    setState(() => _loading = true);
    try {
      final found = await NartodramaService.extract(url, episodeNumber: number);
      if (!mounted || found.isEmpty) return;
      final fresh = found.first;
      await EpisodeCacheService.saveOne(url, fresh);
      if (!mounted) return;
      _mergeEpisode(fresh);
      await _openCurrent();
    } catch (_) {
      if (mounted) {
        setState(
          () => _errorText = 'Lien vidéo indisponible pour l’épisode $number.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Cherche l'épisode dans la liste, puis dans le cache SQLite, puis sur le site.
  Future<Episode?> _resolveEpisode(int number) async {
    final seriesUrl = widget.seriesUrl;
    if (seriesUrl != null) {
      final local = await OfflineDownloadService.instance.localFileFor(
        seriesUrl,
        number,
      );
      if (local != null) {
        for (final e in _playlist) {
          if (e.number == number) return e;
        }
        final cachedLocal = await DatabaseService.instance.loadEpisodes(
          seriesUrl,
        );
        for (final e in cachedLocal) {
          if (e.number == number) {
            _mergeEpisode(e);
            return e;
          }
        }
        final placeholder = Episode(number: number, url: '');
        _mergeEpisode(placeholder);
        return placeholder;
      }
    }
    for (final e in _playlist) {
      if (e.number == number && e.url.isNotEmpty) return e;
    }
    if (seriesUrl == null) return null;
    final cached = await DatabaseService.instance.loadEpisodes(seriesUrl);
    for (final e in cached) {
      if (e.number == number && e.url.isNotEmpty) {
        _mergeEpisode(e);
        return e;
      }
    }
    try {
      final found = await NartodramaService.extract(
        seriesUrl,
        episodeNumber: number,
      );
      if (found.isEmpty) return null;
      final ep = found.first;
      await EpisodeCacheService.saveOne(seriesUrl, ep);
      _mergeEpisode(ep);
      return ep;
    } catch (_) {
      return null;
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
                    child: Text(
                      'Piste vidéo',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  ListTile(
                    dense: true,
                    title: const Text('Automatique'),
                    trailing: current.video.id == 'no'
                        ? const Icon(Icons.check, size: 18)
                        : null,
                    onTap: () {
                      _player.setVideoTrack(VideoTrack.no());
                      Navigator.pop(ctx);
                    },
                  ),
                  ...tracks.video
                      .where((v) => v.id != 'no')
                      .map(
                        (v) => ListTile(
                          dense: true,
                          title: Text(
                            v.title ??
                                (v.h != null ? '${v.h}p' : 'Vidéo ${v.id}'),
                          ),
                          subtitle: v.h != null
                              ? Text('${v.w ?? '?'}×${v.h}')
                              : null,
                          trailing: current.video.id == v.id
                              ? const Icon(Icons.check, size: 18)
                              : null,
                          onTap: () {
                            _player.setVideoTrack(v);
                            Navigator.pop(ctx);
                          },
                        ),
                      ),
                  const Divider(),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Text(
                      'Sous-titres',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  ListTile(
                    dense: true,
                    title: const Text('Désactivés'),
                    trailing: current.subtitle.id == 'no'
                        ? const Icon(Icons.check, size: 18)
                        : null,
                    onTap: () {
                      _player.setSubtitleTrack(SubtitleTrack.no());
                      setState(() => _usingExternalSub = false);
                      Navigator.pop(ctx);
                    },
                  ),
                  if (_externalSubUri != null)
                    ListTile(
                      dense: true,
                      title: const Text('Sous-titres du site'),
                      subtitle: const Text('Piste externe (nartodrama)'),
                      trailing: _usingExternalSub && current.subtitle.id != 'no'
                          ? const Icon(Icons.check, size: 18)
                          : null,
                      onTap: () async {
                        Navigator.pop(ctx);
                        _externalSubUriAppliedManually();
                      },
                    ),
                  ...tracks.subtitle
                      .where((s) => s.id != 'no')
                      .map(
                        (s) => ListTile(
                          dense: true,
                          title: Text(s.title ?? s.language ?? 'Piste ${s.id}'),
                          trailing: current.subtitle.id == s.id
                              ? const Icon(Icons.check, size: 18)
                              : null,
                          onTap: () {
                            _player.setSubtitleTrack(s);
                            setState(() => _usingExternalSub = false);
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

  bool _completedCurrent = false;
  StreamSubscription<bool>? _playingSub;
  Timer? _progressTimer;

  Future<void> _markCurrentCompleted() async {
    final seriesUrl = widget.seriesUrl;
    final number = _current.number;
    if (seriesUrl == null || _completedCurrent) return;
    _completedCurrent = true;
    final epUrl = _current.url;
    if (epUrl.isNotEmpty) {
      await WatchedService.markWatched(epUrl);
    }
    await ProgressService.save(seriesUrl, number, 0);
  }

  Future<void> _saveProgress() async {
    if (widget.seriesUrl == null || _completedCurrent) return;
    final pos = _player.state.position.inSeconds;
    final dur = _player.state.duration.inSeconds;
    if (isEpisodeFinished(pos, dur)) {
      await _markCurrentCompleted();
      return;
    }
    if (pos <= 0) return;
    await ProgressService.save(widget.seriesUrl!, _current.number, pos);
  }

  Future<void> _prev() async {
    if (_index == 0 || _advancing) return;
    _advancing = true;
    await _saveProgress();
    if (!mounted) return;
    setState(() => _index--);
    await _openCurrent();
    _advancing = false;
  }

  Future<void> _next({bool auto = false}) async {
    if (_advancing || !_hasNext) return;
    _advancing = true;
    await _saveProgress();
    final targetNumber = _index < _playlist.length - 1
        ? _playlist[_index + 1].number
        : _current.number + 1;
    final ep = await _resolveEpisode(targetNumber);
    if (!mounted) return;
    if (ep == null) {
      if (!auto) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Épisode $targetNumber indisponible')),
        );
      } else {
        setState(
          () => _errorText =
              'Épisode suivant ($targetNumber) indisponible pour le moment.',
        );
      }
      _advancing = false;
      return;
    }
    if (!mounted) return;
    setState(() => _index = _playlist.indexWhere((e) => e.number == ep.number));
    await _openCurrent();
    _advancing = false;
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    _playingSub?.cancel();
    _tracksSub?.cancel();
    _completedSub?.cancel();
    _errorSub?.cancel();
    _saveProgress();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Flexible(
              child: Text(_current.title, overflow: TextOverflow.ellipsis),
            ),
            if (widget.isDubbed || _current.isDubbed)
              Tooltip(
                message: 'Traduction vocale (doublage)',
                child: const Padding(
                  padding: EdgeInsets.only(left: 8),
                  child: Icon(Icons.record_voice_over, size: 20),
                ),
              ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(_locked ? Icons.lock : Icons.lock_open),
            tooltip: _locked
                ? 'Déverrouiller les commandes'
                : 'Verrouiller les commandes',
            onPressed: () => setState(() => _locked = !_locked),
          ),
          IconButton(
            icon: Icon(
              _autoPlay ? Icons.play_circle : Icons.play_circle_outline,
              color: _autoPlay ? Theme.of(context).colorScheme.primary : null,
            ),
            tooltip: _autoPlay
                ? 'Lecture auto : activée'
                : 'Lecture auto : désactivée',
            onPressed: () => setState(() => _autoPlay = !_autoPlay),
          ),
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
                Center(
                  child: Video(
                    controller: _controller,
                    fill: Colors.black,
                    wakelock: true,
                    controls: _buildPlayerControls,
                  ),
                ),
                if (_loading) const Center(child: CircularProgressIndicator()),
                if (_errorText != null)
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 16,
                    child: Card(
                      color: Colors.black87,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          _errorText!,
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                  ),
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
                  onPressed: _locked || _index == 0 ? null : _prev,
                ),
                Text('${_index + 1} / ${_playlist.length}'),
                IconButton(
                  icon: const Icon(Icons.skip_next),
                  onPressed: _locked || !_hasNext || _advancing
                      ? null
                      : () => _next(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
