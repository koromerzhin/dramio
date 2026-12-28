import 'package:material_ui/material_ui.dart';

import '../services/database_service.dart';
import '../services/favorites_service.dart';
import '../services/notification_service.dart';
import '../services/theme_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _bgEnabled = true;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    NotificationService.isBackgroundEnabled().then((v) {
      if (mounted) setState(() => _bgEnabled = v);
    });
  }

  Future<void> _runCheckNow() async {
    setState(() => _checking = true);
    try {
      final found = await NotificationService.checkNow();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(found.isEmpty
            ? 'Aucun nouvel épisode trouvé dans les favoris.'
            : '${found.length} favori(s) ont de nouveaux épisodes.')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Vérification échouée : $e')));
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<bool> _confirm(BuildContext context, String title) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: const Text('Cette action est irréversible.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Vider')),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _clear(BuildContext context, String title, Future<void> Function() action, String message) async {
    if (!await _confirm(context, title)) return;
    await action();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Paramètres')),
      body: ValueListenableBuilder<ThemeMode>(
        valueListenable: themeModeNotifier,
        builder: (ctx, mode, _) => ListView(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text('Apparence', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
            RadioGroup<ThemeMode>(
              groupValue: mode,
              onChanged: (v) { if (v != null) setThemeMode(v); },
              child: Column(
                children: [
                  const RadioListTile<ThemeMode>(
                    title: Text('Système'),
                    subtitle: Text('Suit le mode du téléphone'),
                    value: ThemeMode.system,
                  ),
                  const RadioListTile<ThemeMode>(
                    title: Text('Clair'),
                    value: ThemeMode.light,
                  ),
                  const RadioListTile<ThemeMode>(
                    title: Text('Sombre'),
                    subtitle: Text('Activer le mode sombre par défaut'),
                    value: ThemeMode.dark,
                  ),
                ],
              ),
            ),
            const Divider(),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text('Notifications', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
            SwitchListTile(
              title: const Text('Nouveaux épisodes en arrière-plan'),
              subtitle: const Text('Vérifie les favoris toutes les heures, même application fermée, et envoie une notification'),
              value: _bgEnabled,
              onChanged: (v) {
                setState(() => _bgEnabled = v);
                NotificationService.setBackgroundEnabled(v);
                if (v) NotificationService.requestPermission();
              },
            ),
            ListTile(
              title: const Text('Vérifier les favoris maintenant'),
              subtitle: const Text('Recherche les nouveaux épisodes et met à jour les badges'),
              trailing: _checking ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.notifications_active_outlined),
              onTap: _checking ? null : _runCheckNow,
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text('Données', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
            ListTile(
              leading: const Icon(Icons.delete_sweep),
              title: const Text('Vider les favoris'),
              subtitle: const Text('Supprime tous les favoris enregistrés'),
              onTap: () => _clear(ctx, 'Vider les favoris ?', FavoritesService.clear, 'Favoris vidés'),
            ),
            ListTile(
              leading: const Icon(Icons.history),
              title: const Text('Vider l’historique'),
              subtitle: const Text('Supprime les histoires consultées récemment'),
              onTap: () => _clear(ctx, 'Vider l’historique ?', () async {
                final db = await DatabaseService.instance.db;
                await db.delete('recents');
              }, 'Historique vidé'),
            ),
            ListTile(
              leading: const Icon(Icons.video_library_outlined),
              title: const Text('Vider le cache des épisodes'),
              subtitle: const Text('Supprime les URLs d’épisodes téléchargées'),
              onTap: () => _clear(ctx, 'Vider le cache des épisodes ?', () async {
                final db = await DatabaseService.instance.db;
                await db.delete('episodes');
              }, 'Cache des épisodes vidé'),
            ),
            ListTile(
              leading: const Icon(Icons.play_arrow_outlined),
              title: const Text('Vider la progression et les épisodes vus'),
              subtitle: const Text('Réinitialise la reprise de lecture'),
              onTap: () => _clear(ctx, 'Vider la progression ?', () async {
                final db = await DatabaseService.instance.db;
                await db.delete('progress');
                await db.update('episodes', {'watched': 0});
              }, 'Progression vidée'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_forever, color: Colors.red),
              title: const Text('Vider toute la base de données', style: TextStyle(color: Colors.red)),
              subtitle: const Text('Tout supprime ; le catalogue sera retéléchargé depuis le site'),
              onTap: () => _clear(ctx, 'Vider toute la base de données ?', DatabaseService.instance.clearAll, 'Base de données vidée'),
            ),
          ],
        ),
      ),
    );
  }
}
