import 'package:dramio/services/update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('compareVersions / isNewerVersion', () {
    test('égalité avec préfixe v et suffixe build', () {
      expect(compareVersions('0.1.0', 'v0.1.0'), 0);
      expect(compareVersions('0.1.0+2', 'v0.1.0'), 0);
      expect(isNewerVersion('0.1.0', 'v0.1.0'), isFalse);
    });

    test('détecte une nouvelle version patch / minor / major', () {
      expect(isNewerVersion('0.1.0', 'v0.1.1'), isTrue);
      expect(isNewerVersion('0.1.9', 'v0.2.0'), isTrue);
      expect(isNewerVersion('0.9.9', 'v1.0.0'), isTrue);
      expect(isNewerVersion('0.1.0', 'v0.1.10'), isTrue);
    });

    test('ignore une version plus ancienne', () {
      expect(isNewerVersion('0.2.0', 'v0.1.9'), isFalse);
      expect(isNewerVersion('1.0.0', 'v0.9.9'), isFalse);
    });
  });
}
