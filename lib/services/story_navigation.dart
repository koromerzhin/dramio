import 'package:flutter/foundation.dart';

import '../models/story.dart';

/// Notifier global pour afficher le détail d'une histoire sans quitter
/// l'écran principal (le menu du bas reste visible).
final ValueNotifier<Story?> selectedStoryNotifier = ValueNotifier<Story?>(null);
