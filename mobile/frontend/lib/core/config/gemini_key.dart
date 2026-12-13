import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'gemini_config.dart';

const _storageKey = 'gemini.api_key';

/// The key saved on this phone. It is read before the app starts (see
/// main.dart) so the very first scan or chat already has it.
final savedGeminiApiKeyProvider = Provider<String>((ref) => '');

Future<String> loadSavedGeminiApiKey() async {
  try {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getString(_storageKey) ?? '';
  } on Exception {
    return ''; // Storage is unavailable; AI features stay unconfigured.
  }
}

/// The user's own Gemini key, kept in app-private storage. A key passed at
/// build time is only used until the user saves one.
final geminiApiKeyProvider = NotifierProvider<GeminiApiKey, String>(
  GeminiApiKey.new,
);

class GeminiApiKey extends Notifier<String> {
  @override
  String build() {
    final saved = ref.watch(savedGeminiApiKeyProvider);
    return saved.isNotEmpty ? saved : GeminiConfig.apiKey;
  }

  /// Saves [value], or removes the saved key when it is empty.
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
}

enum GeminiKeyCheck { works, rejected, unverified }

/// Looks up the model with the key, which costs no quota.
Future<GeminiKeyCheck> checkGeminiApiKey(Dio dio, String key) async {
  // Anything else cannot be a key, nor be sent in a header.
  if (!RegExp(r'^[\x21-\x7E]+$').hasMatch(key)) return GeminiKeyCheck.rejected;
  try {
    final response = await dio.get<String>(
      '${GeminiConfig.apiBaseUrl}/models/${GeminiConfig.model}',
      options: Options(
        headers: {'x-goog-api-key': key},
        responseType: ResponseType.plain,
        validateStatus: (_) => true,
      ),
    );
    return switch (response.statusCode) {
      200 => GeminiKeyCheck.works,
      400 || 401 || 403 => GeminiKeyCheck.rejected,
      _ => GeminiKeyCheck.unverified,
    };
  } on DioException {
    return GeminiKeyCheck.unverified;
  }
}

final geminiKeyCheckProvider =
    Provider<Future<GeminiKeyCheck> Function(String)>(
      (ref) => (key) async {
        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 10),
          ),
        );
        try {
          return await checkGeminiApiKey(dio, key);
        } finally {
          dio.close();
        }
      },
    );
