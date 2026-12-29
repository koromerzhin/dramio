import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/story.dart';
import 'database_service.dart';
import 'story_navigation.dart';

String canonicalStoryUrl(String raw) {
  final m = RegExp(r'/detail/watch/([^/?#]+)').firstMatch(raw.trim());
  if (m == null) return raw.trim();
  return 'https://nartodrama.com/detail/watch/${m.group(1)}?lang=fr-FR';
}

String? _slugOf(String storyUrl) {
  return RegExp(r'/detail/watch/([^/?#]+)')
      .firstMatch(canonicalStoryUrl(storyUrl))
      ?.group(1);
}

String buildStoryShareLink(String storyUrl) {
  final clean = canonicalStoryUrl(storyUrl);
  final slug = _slugOf(clean);
  if (slug != null && slug.isNotEmpty) {
    return 'dramio://story/$slug';
  }
  return Uri(
    scheme: 'dramio',
    host: 'story',
    queryParameters: {'url': clean},
  ).toString();
}

/// Lien HTTPS (Android App Link vérifié) : reconnu comme un lien web par tous les
/// scanners QR et applications de messagerie, ouvre directement Dramio.
String buildStoryQrLink(String storyUrl) {
  final slug = _slugOf(storyUrl);
  if (slug != null && slug.isNotEmpty) {
    return 'https://koromerzhin.github.io/dramio/s/?slug=${Uri.encodeQueryComponent(slug)}';
  }
  return buildStoryShareLink(storyUrl);
}

String? extractStoryUrlFromShareLink(String input) {
  final text = input.trim();
  if (text.isEmpty) return null;
  final lm = RegExp(
    r'https?://koromerzhin\.github\.io/dramio/s/?[^\s<>"»«]*',
    caseSensitive: false,
  ).firstMatch(text);
  if (lm != null) {
    final rawUrl = lm.group(0)!.replaceAll(RegExp(r'[.,;!?)]+$'), '');
    final slug = Uri.tryParse(rawUrl)?.queryParameters['slug'];
    if (slug != null && slug.isNotEmpty) {
      return canonicalStoryUrl('https://nartodrama.com/detail/watch/$slug');
    }
  }
  final uri = Uri.tryParse(text);
  if (uri != null && uri.scheme == 'dramio') {
    final target = uri.queryParameters['url'];
    if (target != null && RegExp(r'/detail/watch/[^/?#]+').hasMatch(target)) {
      return canonicalStoryUrl(target);
    }
    if (uri.host == 'story' && uri.pathSegments.isNotEmpty) {
      final slug = uri.pathSegments.first.trim();
      if (slug.isNotEmpty) {
        return canonicalStoryUrl('https://nartodrama.com/detail/watch/$slug');
      }
    }
    if (uri.host != 'story' && uri.host.isNotEmpty) {
      return canonicalStoryUrl(
        'https://nartodrama.com/detail/watch/${uri.host}',
      );
    }
    return null;
  }
  if (RegExp(
    r'https?://[^/\s]*nartodrama\.com/detail/watch/[^/?#\s]+',
    caseSensitive: false,
  ).hasMatch(text)) {
    final m = RegExp(
      r'https?://[^/\s]*nartodrama\.com/detail/watch/[^/?#\s]+',
      caseSensitive: false,
    ).firstMatch(text);
    return canonicalStoryUrl(m!.group(0)!);
  }
  final dm = RegExp(
    r'dramio://[^\s<>"»«]+',
    caseSensitive: false,
  ).firstMatch(text);
  if (dm != null) {
    final candidate = dm.group(0)!.replaceAll(RegExp(r'[.,;!?)]+$'), '');
    if (candidate != text) return extractStoryUrlFromShareLink(candidate);
  }
  return null;
}

class ShareLinkService {
  ShareLinkService._();
  static final ShareLinkService instance = ShareLinkService._();

  static const MethodChannel _channel = MethodChannel('dramio/links');

  Future<void> init() async {
    if (kIsWeb || !Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onLink' && call.arguments is String) {
        await openLink(call.arguments as String);
      }
    });
    try {
      final initial = await _channel.invokeMethod<String>('getInitialLink');
      if (initial != null && initial.isNotEmpty) {
        await openLink(initial);
      }
    } catch (_) {}
  }

  Future<bool> shareText(String text, String subject) async {
    if (!kIsWeb && Platform.isAndroid) {
      await _channel.invokeMethod('shareText', {
        'text': text,
        'subject': subject,
      });
      return true;
    }
    await Clipboard.setData(ClipboardData(text: text));
    return false; // false = copié dans le presse-papiers (desktop)
  }

  Future<bool> openLink(String raw) async {
    final storyUrl = extractStoryUrlFromShareLink(raw);
    if (storyUrl == null) return false;
    final m = RegExp(r'/detail/watch/([^/?#]+)').firstMatch(storyUrl);
    final slug = m!.group(1)!;

    // Réutilise l’URL déjà en base (même slug, paramètres from=… éventuels) pour retrouver favoris/historique.
    final bySlug = await DatabaseService.instance.getStoryUrlsBySlug();
    final existingUrl = bySlug[slug];
    if (existingUrl != null) {
      final existing = await DatabaseService.instance.getStory(existingUrl);
      if (existing != null) {
        await DatabaseService.instance.addRecent(existing.url);
        selectedStoryNotifier.value = existing;
        return true;
      }
    }

    // Ouvre immédiatement un titre provisoire lisible : StoryDetailScreen charge
    // et sauvegarde lui-même les vraies infos (titre, affiche, nb épisodes, tags).
    final readable = slug
        .split('-')
        .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
    final story = Story(title: readable, imageUrl: '', url: storyUrl);
    await DatabaseService.instance.upsertStory(null, story);
    await DatabaseService.instance.addRecent(story.url);
    selectedStoryNotifier.value = story;
    return true;
  }
}
