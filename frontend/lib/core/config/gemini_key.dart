import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'gemini_config.dart';

const _storageKey = 'gemini.api_key';

/// The user's own Gemini key, kept in app-private storage. A key passed at
/// build time is only used until the user saves one.
final geminiApiKeyProvider = NotifierProvider<GeminiApiKey, String>(
  GeminiApiKey.new,
);

class GeminiApiKey extends Notifier<String> {
  @override
  String build() {
    _load();
    return GeminiConfig.apiKey;
  }

  Future<void> save(String value) async {
    final key = value.trim();
    final preferences = await SharedPreferences.getInstance();
    if (key.isEmpty) {
      await preferences.remove(_storageKey);
    } else {
      await preferences.setString(_storageKey, key);
    }
    state = key.isEmpty ? GeminiConfig.apiKey : key;
  }

  Future<void> _load() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final saved = preferences.getString(_storageKey);
      if (saved != null && saved.isNotEmpty && ref.mounted) state = saved;
    } on Exception {
      // Storage is unavailable; AI features stay unconfigured.
    }
  }
}
