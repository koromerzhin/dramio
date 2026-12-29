import 'package:dramio/services/progress_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('isEpisodeFinished only true near or past the end', () {
    expect(isEpisodeFinished(0, 0), isFalse);
    expect(isEpisodeFinished(120, 1200), isFalse);
    expect(isEpisodeFinished(1139, 1200), isFalse); // remaining 61s
    expect(isEpisodeFinished(1130, 1200), isFalse); // 94.1%, remaining 70s
    expect(isEpisodeFinished(1141, 1200), isTrue); // 95.08%
    expect(isEpisodeFinished(1185, 1200), isTrue); // remaining 15s
    expect(isEpisodeFinished(1200, 1200), isTrue);
  });
}
