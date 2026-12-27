import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _key = 'theme_mode';

final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.system);

Future<void> loadThemeMode() async {
  final prefs = await SharedPreferences.getInstance();
  final v = prefs.getString(_key) ?? 'system';
  themeModeNotifier.value = _parse(v);
}

Future<void> setThemeMode(ThemeMode mode) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_key, _name(mode));
  themeModeNotifier.value = mode;
}

String _name(ThemeMode m) => m == ThemeMode.dark
    ? 'dark'
    : m == ThemeMode.light
        ? 'light'
        : 'system';

ThemeMode _parse(String v) => v == 'dark'
    ? ThemeMode.dark
    : v == 'light'
        ? ThemeMode.light
        : ThemeMode.system;