import 'dart:io';

import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// The dictionary outside Yomu's own: the iPhone's built-in dictionary
/// sheet (see `ios/Runner/DictionaryPlugin.swift`), the Mac's Dictionary
/// app, an Android app that defines selected text, or a web search.
abstract final class SystemDictionary {
  static const _channel = MethodChannel('yomu/dictionary');

  /// Shows [word] in the dictionary sheet. Returns false where there is no
  /// such sheet, so the caller can fall back to something else.
  static Future<bool> show(String word) async {
    if (!Platform.isIOS) return false;
    try {
      return await _channel.invokeMethod<bool>('show', word) ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// What [lookUpElsewhere] opens, for a button.
  static String get label {
    if (Platform.isIOS) return 'System dictionary';
    if (Platform.isMacOS) return 'Dictionary app';
    if (Platform.isAndroid) return 'Another app';
    return 'Web search';
  }

  /// Looks [word] up with the best thing the platform has.
  static Future<void> lookUpElsewhere(String word) async {
    final encoded = Uri.encodeComponent(word);
    if (Platform.isAndroid) {
      try {
        final intent = AndroidIntent(
          action: 'android.intent.action.PROCESS_TEXT',
          type: 'text/plain',
          arguments: {
            'android.intent.extra.PROCESS_TEXT': word,
            'android.intent.extra.PROCESS_TEXT_READONLY': true,
          },
        );
        await intent.launch();
        return;
      } catch (e) {
        debugPrint('Dictionary intent failed: $e');
      }
    }
    if (Platform.isIOS && await show(word)) return;
    if (Platform.isIOS || Platform.isMacOS) {
      final dictUri = Uri.parse('x-dictionary:r:$encoded');
      if (await canLaunchUrl(dictUri)) {
        await launchUrl(dictUri);
        return;
      }
    }
    // No system dictionary to hand the word to (Linux, Windows, or the above
    // failed): look it up on the web.
    await launchUrl(
      Uri.parse('https://www.google.com/search?q=define+$encoded'),
      mode: LaunchMode.externalApplication,
    );
  }
}
