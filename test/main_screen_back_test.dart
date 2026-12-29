import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dramio/models/story.dart';
import 'package:dramio/screens/main_screen.dart';
import 'package:dramio/services/story_navigation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late String tmpDir;

  setUp(() {
    tmpDir = Directory.systemTemp.createTempSync('dramio_widget_test_').path;
    SharedPreferences.setMockInitialValues({});
    selectedStoryNotifier.value = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tmpDir,
        );
  });

  tearDown(() {
    selectedStoryNotifier.value = null;
    final dir = Directory(tmpDir);
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  Future<void> pumpUntil(WidgetTester tester, bool Function() condition) async {
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await tester.pump();
      if (condition()) {
        await tester.pump();
        return;
      }
    }
  }

  testWidgets('bottom menu button closes open story and switches tab', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(const MaterialApp(home: MainScreen()));
      await pumpUntil(
        tester,
        () => find.text('Paramètres').evaluate().isNotEmpty,
      );
      selectedStoryNotifier.value = const Story(
        title: 'Test Story',
        imageUrl: '',
        url: 'https://nartodrama.com/detail/watch/test-story',
      );
      await pumpUntil(
        tester,
        () => find.text('Test Story').evaluate().isNotEmpty,
      );
      expect(find.text('Test Story'), findsWidgets);

      await tester.tap(find.text('Paramètres'));
      await pumpUntil(
        tester,
        () =>
            selectedStoryNotifier.value == null &&
            tester
                    .widget<NavigationBar>(find.byType(NavigationBar))
                    .selectedIndex ==
                4,
      );

      expect(selectedStoryNotifier.value, isNull);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        4,
      );
    });
  });

  testWidgets('back gesture closes open story then goes to previous tab', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(const MaterialApp(home: MainScreen()));
      await pumpUntil(tester, () => find.text('Favoris').evaluate().isNotEmpty);
      await tester.tap(find.text('Favoris'));
      await pumpUntil(
        tester,
        () =>
            tester
                .widget<NavigationBar>(find.byType(NavigationBar))
                .selectedIndex ==
            1,
      );

      selectedStoryNotifier.value = const Story(
        title: 'Test Story',
        imageUrl: '',
        url: 'https://nartodrama.com/detail/watch/test-story',
      );
      await pumpUntil(
        tester,
        () => find.text('Test Story').evaluate().isNotEmpty,
      );

      await tester.binding.handlePopRoute();
      await pumpUntil(tester, () => selectedStoryNotifier.value == null);
      expect(selectedStoryNotifier.value, isNull);
      expect(find.byType(MainScreen), findsOneWidget);

      await tester.binding.handlePopRoute();
      await pumpUntil(
        tester,
        () =>
            tester
                .widget<NavigationBar>(find.byType(NavigationBar))
                .selectedIndex ==
            0,
      );
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        0,
      );
      expect(find.byType(MainScreen), findsOneWidget);
    });
  });
}
