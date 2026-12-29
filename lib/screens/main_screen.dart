import 'package:material_ui/material_ui.dart';

import '../services/story_navigation.dart';
import 'favorites_screen.dart';
import 'home_screen.dart';
import 'm3u_screen.dart';
import 'recents_screen.dart';
import 'settings_screen.dart';
import 'story_detail_screen.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _index = 0;

  void _onHorizontalDragEnd(DragEndDetails details) {
    final v = details.primaryVelocity ?? 0;
    if (v < -250) {
      if (_index < 4) setState(() => _index++);
    } else if (v > 250) {
      if (_index > 0) setState(() => _index--);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<dynamic>(
      valueListenable: selectedStoryNotifier,
      builder: (ctx, selectedStory, _) {
        return Scaffold(
          body: Stack(
            children: [
              IndexedStack(
                index: _index,
                children: [
                  const HomeScreen(),
                  FavoritesScreen(active: _index == 1),
                  const RecentsScreen(),
                  const M3uScreen(),
                  const SettingsScreen(),
                ],
              ),
              if (selectedStory != null)
                Positioned.fill(
                  child: StoryDetailScreen(
                    key: ValueKey(selectedStory.url),
                    story: selectedStory,
                    onClose: () => selectedStoryNotifier.value = null,
                  ),
                ),
            ],
          ),
          bottomNavigationBar: GestureDetector(
            onHorizontalDragEnd: (d) {
              if (selectedStory == null) _onHorizontalDragEnd(d);
            },
            child: NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: (i) => setState(() => _index = i),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home),
                  label: 'Catalogue',
                ),
                NavigationDestination(
                  icon: Icon(Icons.star_outline),
                  selectedIcon: Icon(Icons.star),
                  label: 'Favoris',
                ),
                NavigationDestination(
                  icon: Icon(Icons.history),
                  label: 'Récents',
                ),
                NavigationDestination(
                  icon: Icon(Icons.playlist_play),
                  label: 'M3U',
                ),
                NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings),
                  label: 'Paramètres',
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
