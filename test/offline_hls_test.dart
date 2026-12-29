import 'package:dramio/services/offline_download_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('hlsMasterVariantUrl picks highest bandwidth variant', () {
    const master = '#EXTM3U\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360\nlow/index.m3u8\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1280x720\nhd/index.m3u8\n';
    expect(hlsMasterVariantUrl(master, 'https://cdn.example.com/sd/master.m3u8?tok=1'),
        'https://cdn.example.com/sd/hd/index.m3u8');
  });

  test('hlsMasterVariantUrl returns null for media playlist', () {
    expect(hlsMasterVariantUrl('#EXTM3U\n#EXTINF:5,\nseg0.ts\n', 'https://cdn.example.com/a.m3u8'), isNull);
  });

  test('hlsItems and renderLocalHls localize keys, map and segments', () {
    const media = '#EXTM3U\n'
        '#EXT-X-TARGETDURATION:6\n'
        '#EXT-X-KEY:METHOD=AES-128,URI="https://keys.example.com/k.bin"\n'
        '#EXT-X-MAP:URI="init.mp4"\n'
        '#EXTINF:5.5,\n'
        'seg0.ts?sig=a\n'
        '#EXTINF:5.5,\n'
        '../sub/seg1.m4s\n'
        '#EXT-X-ENDLIST\n';
    final items = hlsItems(media, 'https://cdn.example.com/path/list.m3u8');
    expect(items, hasLength(4));
    expect(items[0].kind, 'key');
    expect(items[1].kind, 'map');
    expect(items[2].remoteUrl, 'https://cdn.example.com/path/seg0.ts?sig=a');
    expect(items[3].remoteUrl, 'https://cdn.example.com/sub/seg1.m4s');

    final rendered = renderLocalHls(media, items);
    expect(rendered, contains('URI="${items[0].localName}"'));
    expect(rendered, contains('URI="${items[1].localName}"'));
    expect(rendered, contains(items[2].localName));
    expect(rendered, contains(items[3].localName));
    expect(rendered, isNot(contains('https://')));
    expect(rendered.trim().endsWith('#EXT-X-ENDLIST'), isTrue);
  });
}
