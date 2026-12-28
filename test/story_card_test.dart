import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:dramio/models/story.dart';
import 'package:dramio/widgets/story_card.dart';

Widget _wrap(Widget child) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(width: 200, height: 320, child: child),
      ),
    ),
  );
}

void main() {
  testWidgets('StoryCard affiche le titre et les badges favori/nouveau', (tester) async {
    const story = Story(
      title: 'Titre test',
      imageUrl: '',
      url: 'https://nartodrama.com/detail/watch/titre-test',
      isFavorite: true,
      hasNewEpisode: true,
    );
    await tester.pumpWidget(_wrap(StoryCard(story: story, onTap: () {})));
    await tester.pump();

    expect(find.text('Titre test'), findsOneWidget);
    expect(find.byIcon(Icons.star), findsOneWidget);
    expect(find.text('Nouveau'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('StoryCard déclenche onTap et onLongPress et masque les badges par défaut', (tester) async {
    var taps = 0;
    var longPresses = 0;
    const story = Story(
      title: 'Autre titre',
      imageUrl: '',
      url: 'https://nartodrama.com/detail/watch/autre-titre',
    );
    await tester.pumpWidget(_wrap(StoryCard(
      story: story,
      onTap: () => taps++,
      onLongPress: () => longPresses++,
    )));
    await tester.pump();

    expect(find.byIcon(Icons.star), findsNothing);
    expect(find.text('Nouveau'), findsNothing);

    await tester.tap(find.text('Autre titre'));
    await tester.pump();
    expect(taps, 1);

    await tester.longPress(find.text('Autre titre'));
    await tester.pump();
    expect(longPresses, 1);
    expect(tester.takeException(), isNull);
  });
}
