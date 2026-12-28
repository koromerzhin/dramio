import 'package:material_ui/material_ui.dart';

import '../models/story.dart';
import '../services/story_navigation.dart';
import 'favorites_screen.dart';
import 'home_screen.dart';
import 'recents_screen.dart';
import 'search_screen.dart';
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
    if (v < -250 && _index < 4) {
      setState(() => _index++);
    } else if (v > 250 && _index > 0) {
      setState(() => _index--);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Story?>(
      valueListenable: selectedStoryNotifier,
      builder: (ctx, story, _) {
        return Scaffold(
          body: Stack(
            children: [
              GestureDetector(
                onHorizontalDragEnd: _onHorizontalDragEnd,
                child: IndexedStack(
                  index: _index,
                  children: [
                    HomeScreen(),
                    SearchScreen(),
                    FavoritesScreen(active: _index == 2),
                    RecentsScreen(),
                    SettingsScreen(),
                  ],
                ),
              ),
              if (story != null)
                PopScope(
                  canPop: false,
                  onPopInvokedWithResult: (_, _) => selectedStoryNotifier.value = null,
                  child: StoryDetailScreen(
                    story: story,
                    onClose: () => selectedStoryNotifier.value = null,
                  ),
                ),
            ],
          ),
          bottomNavigationBar: GestureDetector(
            onHorizontalDragEnd: story != null ? null : _onHorizontalDragEnd,
            child: NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: (i) {
                selectedStoryNotifier.value = null;
                setState(() => _index = i);
              },
              destinations: const [
                NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Catalogue'),
                NavigationDestination(icon: Icon(Icons.search), label: 'Recherche'),
                NavigationDestination(icon: Icon(Icons.star_border), selectedIcon: Icon(Icons.star), label: 'Favoris'),
                NavigationDestination(icon: Icon(Icons.history), label: 'Récents'),
                NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'Paramètres'),
              ],
            ),
          ),
        );
      },
    );
  }
}
