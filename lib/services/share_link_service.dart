import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/story.dart';
import 'database_service.dart';
import 'nartodrama_service.dart';
import 'story_navigation.dart';

String canonicalStoryUrl(String raw) {
  final m = RegExp(r'/detail/watch/([^/?#]+)').firstMatch(raw.trim());
  if (m == null) return raw.trim();
  return 'https://nartodrama.com/detail/watch/${m.group(1)}?lang=fr-FR';
}

String buildStoryShareLink(String storyUrl) {
  final clean = canonicalStoryUrl(storyUrl);
  return Uri(
    scheme: 'dramio',
    host: 'story',
    queryParameters: {'url': clean},
  ).toString();
}

String? extractStoryUrlFromShareLink(String input) {
  final text = input.trim();
  if (text.isEmpty) return null;
  final uri = Uri.tryParse(text);
  if (uri != null && uri.scheme == 'dramio') {
    final target = uri.queryParameters['url'];
    if (target != null && RegExp(r'/detail/watch/[^/?#]+').hasMatch(target)) {
      return canonicalStoryUrl(target);
    }
    final pathSlug = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '';
    if (uri.host == 'story' &&
        pathSlug.isNotEmpty &&
        uri.queryParameters['url'] == null) {
      return canonicalStoryUrl('https://nartodrama.com/detail/watch/$pathSlug');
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

    Story story;
    try {
      final detail = await NartodramaService.fetchStoryDetail(storyUrl);
      story = detail.story.copyWith(url: storyUrl);
    } catch (_) {
      final readable = slug
          .split('-')
          .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
          .join(' ');
      story = Story(title: readable, imageUrl: '', url: storyUrl);
    }
    await DatabaseService.instance.upsertStory(null, story);
    await DatabaseService.instance.addRecent(story.url);
    selectedStoryNotifier.value = story;
    return true;
  }
}
