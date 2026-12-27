import 'package:material_ui/material_ui.dart';

import '../services/favorites_service.dart';
import '../services/theme_service.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Paramètres')),
      body: ValueListenableBuilder<ThemeMode>(
        valueListenable: themeModeNotifier,
        builder: (ctx, mode, _) => ListView(
          children: [
            SwitchListTile(
              title: const Text('Mode sombre'),
              subtitle: const Text('Activer le thème sombre'),
              value: mode == ThemeMode.dark,
              onChanged: (v) => setThemeMode(v ? ThemeMode.dark : ThemeMode.light),
            ),
            ListTile(
              leading: const Icon(Icons.delete_sweep),
              title: const Text('Vider les favoris'),
              subtitle: const Text('Supprime tous les favoris enregistrés'),
              onTap: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Vider les favoris ?'),
                    content: const Text('Cette action est irréversible.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
                      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Vider')),
                    ],
                  ),
                );
                if (ok == true) {
                  await FavoritesService.clear();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Favoris vidés')));
                  }
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}