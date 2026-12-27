import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'screens/main_screen.dart';
import 'services/theme_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await loadThemeMode();
  runApp(const ShowDramaApp());
}

class ShowDramaApp extends StatelessWidget {
  const ShowDramaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeModeNotifier,
      builder: (ctx, mode, _) => MaterialApp(
        title: 'ShowDrama',
        debugShowCheckedModeBanner: false,
        themeMode: mode,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
          useMaterial3: true,
        ),
        darkTheme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple, brightness: Brightness.dark),
          useMaterial3: true,
        ),
        home: const MainScreen(),
      ),
    );
  }
}