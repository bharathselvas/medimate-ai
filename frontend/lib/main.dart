import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/config/gemini_key.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final geminiKey = await loadSavedGeminiApiKey();
  runApp(
    ProviderScope(
      overrides: [savedGeminiApiKeyProvider.overrideWithValue(geminiKey)],
      child: const MediMateApp(),
    ),
  );
}
