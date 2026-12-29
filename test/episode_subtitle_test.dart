import 'package:dramio/models/episode.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('normalizeSubtitleUrl keeps valid non-empty URLs only', () {
    expect(normalizeSubtitleUrl(null), isNull);
    expect(normalizeSubtitleUrl(123), isNull);
    expect(normalizeSubtitleUrl(''), isNull);
    expect(normalizeSubtitleUrl('   '), isNull);
    expect(
      normalizeSubtitleUrl(' https://cdn.test/fr.srt '),
      'https://cdn.test/fr.srt',
    );
  });

  test('subtitleFileExtension detects vtt vs srt', () {
    expect(subtitleFileExtension(null), 'srt');
    expect(subtitleFileExtension('https://cdn.test/fr.srt'), 'srt');
    expect(subtitleFileExtension('https://cdn.test/fr.VTT?token=abc'), 'vtt');
    expect(subtitleFileExtension('https://cdn.test/subs/download'), 'srt');
  });

  test('Episode carries subtitleUrl and copyWith preserves it', () {
    const ep = Episode(
      number: 3,
      url: 'https://cdn.test/ep3.mp4',
      subtitleUrl: 'https://cdn.test/ep3.fr.vtt',
    );
    expect(ep.subtitleUrl, 'https://cdn.test/ep3.fr.vtt');
    final updated = ep.copyWith(url: 'https://cdn.test/ep3-new.mp4');
    expect(updated.url, 'https://cdn.test/ep3-new.mp4');
    expect(updated.subtitleUrl, 'https://cdn.test/ep3.fr.vtt');
    expect(updated.title, 'Épisode 3');
  });
}
