import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../services/app_settings.dart';
import '../services/database_service.dart';
import '../services/favorites_service.dart';
import '../services/notification_service.dart';
import '../services/offline_download_service.dart';
import '../services/update_service.dart';
import 'downloads_screen.dart';
import '../services/theme_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _bgEnabled = true;
  bool _checking = false;
  String? _appVersionLabel;
  bool _checkingUpdate = false;
  AppUpdateInfo? _lastUpdateResult;
  String? _updateError;

  @override
  void initState() {
    super.initState();
    NotificationService.isBackgroundEnabled().then((v) {
      if (mounted) setState(() => _bgEnabled = v);
    });
    UpdateService.instance.currentVersion().then((version) {
      if (mounted) setState(() => _appVersionLabel = version);
    });
  }

  Future<void> _checkUpdates() async {
    setState(() {
      _checkingUpdate = true;
      _updateError = null;
    });
    try {
      final info = await UpdateService.instance.checkForUpdate();
      if (!mounted) return;
      setState(() => _lastUpdateResult = info);
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _updateError = e.toString().replaceFirst('Exception: ', ''),
      );
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  String _intervalLabel(int m) {
    if (m < 60) return 'toutes les $m min';
    if (m == 60) return 'toutes les heures';
    if (m % 60 == 0) return 'toutes les ${m ~/ 60} heures';
    return 'toutes les ${(m / 60).toStringAsFixed(1)} heures';
  }

  Future<void> _runCheckNow() async {
    setState(() => _checking = true);
    try {
      final found = await NotificationService.checkNow();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            found.isEmpty
                ? 'Aucun nouvel épisode trouvé dans les favoris.'
                : '${found.length} favori(s) ont de nouveaux épisodes.',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Vérification échouée : $e')));
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<bool> _confirm(
    BuildContext context,
    String title, {
    String confirmLabel = 'Confirmer',
    bool irreversible = true,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(
          irreversible
              ? 'Cette action est irréversible.'
              : 'Voulez-vous continuer ?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return ok == true;
  }

  void _toast(BuildContext context, String message) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _clear(
    BuildContext context,
    String title,
    Future<void> Function() action,
    String message,
  ) async {
    if (!await _confirm(context, title, confirmLabel: 'Vider')) return;
    await action();
    DatabaseService.changeNotifier.value++;
    if (context.mounted) _toast(context, message);
  }

  Future<void> _exportDb(BuildContext context) async {
    final status = await DatabaseService.instance.exportBackup();
    if (!context.mounted) return;
    if (status == 'ok') {
      _toast(context, 'Sauvegarde de la base exportée.');
    } else if (status != 'cancelled') {
      _toast(context, 'Échec de la sauvegarde : $status');
    }
  }

  Future<void> _importDb(BuildContext context) async {
    if (!await _confirm(
      context,
      'Restaurer une sauvegarde ?',
      confirmLabel: 'Restaurer',
      irreversible: false,
    )) {
      return;
    }
    if (!context.mounted) {
      return;
    }
    _toast(context, 'Sélectionnez le fichier de sauvegarde (.db)…');
    final status = await DatabaseService.instance.importBackup();
    if (!context.mounted) return;
    if (status == 'ok') {
      _toast(context, 'Base de données restaurée avec succès.');
    } else if (status != 'cancelled') {
      _toast(context, 'Restauration impossible : $status');
    }
  }

  Widget _header(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
    child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
  );

  Widget _dropdown<T>({
    required String label,
    required T value,
    required List<(T, String)> options,
    required ValueChanged<T> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: DropdownButtonFormField<T>(
        initialValue: value,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
        items: options
            .map((o) => DropdownMenuItem<T>(value: o.$1, child: Text(o.$2)))
            .toList(),
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = AppSettings.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('Paramètres')),
      body: ListenableBuilder(
        listenable: Listenable.merge([
          themeModeNotifier,
          settings.siteLang,
          settings.catalogPageSize,
          settings.catalogSort,
          settings.checkMinutes,
          settings.preferredQuality,
          settings.subtitleMode,
        ]),
        builder: (ctx, _) {
          final isAndroid = Platform.isAndroid;
          return ListView(
            children: [
              _header('Apparence'),
              RadioGroup<ThemeMode>(
                groupValue: themeModeNotifier.value,
                onChanged: (v) {
                  if (v != null) setThemeMode(v);
                },
                child: const Column(
                  children: [
                    RadioListTile<ThemeMode>(
                      title: Text('Système'),
                      subtitle: Text('Suit le mode du téléphone'),
                      value: ThemeMode.system,
                    ),
                    RadioListTile<ThemeMode>(
                      title: Text('Clair'),
                      value: ThemeMode.light,
                    ),
                    RadioListTile<ThemeMode>(
                      title: Text('Sombre'),
                      subtitle: Text('Activer le mode sombre par défaut'),
                      value: ThemeMode.dark,
                    ),
                  ],
                ),
              ),
              const Divider(),
              _header('Site & Catalogue'),
              _dropdown<String>(
                label: 'Langue du site par défaut',
                value: settings.siteLang.value,
                options: const [
                  ('fr-FR', 'Français (fr-FR)'),
                  ('en-US', 'Anglais (en-US)'),
                  ('es-ES', 'Espagnol (es-ES)'),
                  ('pt-BR', 'Portugais (pt-BR)'),
                  ('id-ID', 'Indonésien (id-ID)'),
                ],
                onChanged: (v) => settings.setSiteLang(v),
              ),
              _dropdown<int>(
                label: 'Histoires par page (Catalogue)',
                value: settings.catalogPageSize.value,
                options: const [(12, '12'), (24, '24'), (48, '48'), (96, '96')],
                onChanged: (v) => settings.setCatalogPageSize(v),
              ),
              _dropdown<String>(
                label: 'Tri du Catalogue',
                value: settings.catalogSort.value,
                options: const [
                  ('alpha', 'Alphabétique (A → Z)'),
                  ('recent', 'Mises à jour récentes'),
                  ('episodes', 'Nombre d’épisodes (décroissant)'),
                ],
                onChanged: (v) => settings.setCatalogSort(v),
              ),
              const Divider(),
              _header('Lecteur vidéo'),
              _dropdown<String>(
                label: 'Qualité vidéo préférée',
                value: settings.preferredQuality.value,
                options: const [
                  ('auto', 'Automatique (meilleure qualité)'),
                  ('hd', 'HD (720p et plus)'),
                  ('sd', 'Économie de données (480p max)'),
                ],
                onChanged: (v) => settings.setPreferredQuality(v),
              ),
              _dropdown<String>(
                label: 'Sous-titres',
                value: settings.subtitleMode.value,
                options: const [
                  ('auto', 'Par défaut du flux'),
                  ('off', 'Désactivés'),
                  ('fr', 'Français si disponible'),
                  ('en', 'Anglais si disponible'),
                ],
                onChanged: (v) => settings.setSubtitleMode(v),
              ),
              const Divider(),
              _header('Notifications'),
              SwitchListTile(
                title: const Text('Nouveaux épisodes en arrière-plan'),
                subtitle: Text(
                  'Vérifie les favoris ${_intervalLabel(settings.checkMinutes.value)}, même application fermée',
                ),
                value: _bgEnabled,
                onChanged: (v) {
                  setState(() => _bgEnabled = v);
                  NotificationService.setBackgroundEnabled(v);
                  if (v) NotificationService.requestPermission();
                },
              ),
              _dropdown<int>(
                label: 'Fréquence des vérifications',
                value: settings.checkMinutes.value,
                options: const [
                  (15, 'Toutes les 15 minutes'),
                  (60, 'Toutes les heures'),
                  (180, 'Toutes les 3 heures'),
                  (1440, 'Une fois par jour'),
                ],
                onChanged: (v) =>
                    NotificationService.setCheckIntervalMinutes(v),
              ),
              ListTile(
                title: const Text('Vérifier les favoris maintenant'),
                subtitle: const Text(
                  'Recherche les nouveaux épisodes et met à jour les badges',
                ),
                trailing: _checking
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.notifications_active_outlined),
                onTap: _checking ? null : _runCheckNow,
              ),
              ListTile(
                leading: const Icon(Icons.notification_add_outlined),
                title: const Text('Envoyer une notification de test'),
                subtitle: const Text(
                  'Vérifie que les notifications s’affichent bien',
                ),
                onTap: () async {
                  await NotificationService.requestPermission();
                  await NotificationService.show(
                    title: 'Dramio',
                    body: 'Notifications activées et fonctionnelles !',
                  );
                },
              ),
              const Divider(),
              _header('Sauvegarde de la base'),
              if (isAndroid) ...[
                ListTile(
                  leading: const Icon(Icons.save_outlined),
                  title: const Text('Exporter la base de données'),
                  subtitle: const Text(
                    'Enregistre une copie .db où vous voulez',
                  ),
                  onTap: () => _exportDb(context),
                ),
                ListTile(
                  leading: const Icon(Icons.restore_outlined),
                  title: const Text('Restaurer une sauvegarde'),
                  subtitle: const Text(
                    'Remplace la base actuelle par un fichier .db',
                  ),
                  onTap: () => _importDb(context),
                ),
              ] else
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    'La sauvegarde par fichier est disponible sur Android (base Linux : showdrama.db dans Documents).',
                  ),
                ),
              const Divider(),
              _header('Données'),
              ListTile(
                leading: const Icon(Icons.delete_sweep),
                title: const Text('Vider les favoris'),
                subtitle: const Text('Supprime tous les favoris enregistrés'),
                onTap: () => _clear(
                  ctx,
                  'Vider les favoris ?',
                  FavoritesService.clear,
                  'Favoris vidés',
                ),
              ),
              ListTile(
                leading: const Icon(Icons.history),
                title: const Text('Vider l’historique'),
                subtitle: const Text(
                  'Supprime les histoires consultées récemment',
                ),
                onTap: () => _clear(ctx, 'Vider l’historique ?', () async {
                  final db = await DatabaseService.instance.db;
                  await db.delete('recents');
                }, 'Historique vidé'),
              ),
              ListTile(
                leading: const Icon(Icons.video_library_outlined),
                title: const Text('Vider le cache des épisodes'),
                subtitle: const Text(
                  'Supprime les URLs d’épisodes téléchargées',
                ),
                onTap: () =>
                    _clear(ctx, 'Vider le cache des épisodes ?', () async {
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
                leading: const Icon(Icons.offline_pin_outlined),
                title: const Text('Téléchargements hors-ligne'),
                subtitle: const Text('Voir et gérer les épisodes téléchargés'),
                onTap: () => Navigator.of(ctx).push(
                  MaterialPageRoute(builder: (_) => const DownloadsScreen()),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.delete_sweep_outlined),
                title: const Text('Vider les téléchargements hors-ligne'),
                subtitle: const Text(
                  'Supprime tous les fichiers vidéo téléchargés',
                ),
                onTap: () => _clear(
                  ctx,
                  'Supprimer tous les épisodes téléchargés ?',
                  OfflineDownloadService.instance.clearAll,
                  'Téléchargements supprimés',
                ),
              ),
              ListTile(
                leading: const Icon(Icons.delete_forever, color: Colors.red),
                title: const Text(
                  'Vider toute la base de données',
                  style: TextStyle(color: Colors.red),
                ),
                subtitle: const Text(
                  'Tout supprime ; le catalogue sera retéléchargé depuis le site',
                ),
                onTap: () => _clear(
                  ctx,
                  'Vider toute la base de données ?',
                  DatabaseService.instance.clearAll,
                  'Base de données vidée',
                ),
              ),
              const Divider(),
              _header('À propos'),
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: const Text('Dramio'),
                subtitle: Text('Version ${_appVersionLabel ?? '…'}'),
              ),
              ListTile(
                leading: _checkingUpdate
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      )
                    : const Icon(Icons.system_update),
                title: const Text('Vérifier les mises à jour'),
                subtitle: const Text(
                  'Vérifie sur GitHub si une nouvelle version existe',
                ),
                enabled: !_checkingUpdate,
                onTap: _checkingUpdate ? null : _checkUpdates,
              ),
              if (_updateError != null)
                ListTile(
                  dense: true,
                  leading: Icon(
                    Icons.error_outline,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  title: Text(
                    _updateError!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (_lastUpdateResult != null && _updateError == null)
                ListTile(
                  leading: Icon(
                    _lastUpdateResult!.isNewer
                        ? Icons.new_releases
                        : Icons.check_circle,
                    color: _lastUpdateResult!.isNewer
                        ? Colors.amber.shade700
                        : Colors.green,
                  ),
                  title: Text(
                    _lastUpdateResult!.isNewer
                        ? 'Nouvelle version disponible : ${_lastUpdateResult!.tagName}'
                        : 'Application à jour (version ${_lastUpdateResult!.currentVersion})',
                  ),
                  subtitle: _lastUpdateResult!.isNewer
                      ? const Text('Ouvrir la release sur GitHub')
                      : null,
                  onTap: _lastUpdateResult!.isNewer
                      ? () => UpdateService.instance.openReleaseUrl(
                          _lastUpdateResult!.releaseUrl,
                        )
                      : null,
                ),
              const SizedBox(height: 24),
            ],
          );
        },
      ),
    );
  }
}
