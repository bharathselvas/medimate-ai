import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/gemini_config.dart';
import '../../core/database/database_providers.dart';
import '../knowledge/providers.dart';
import 'data/chat_models.dart';
import 'data/chat_repository.dart';
import 'data/gemini_chat_service.dart';

final geminiChatServiceProvider = Provider<GeminiChatService>((ref) {
  final dio = Dio(
    BaseOptions(
      connectTimeout: GeminiConfig.connectTimeout,
      sendTimeout: GeminiConfig.sendTimeout,
      receiveTimeout: GeminiConfig.receiveTimeout,
    ),
  );
  ref.onDispose(() => dio.close(force: true));
  return GeminiChatService(
    dio: dio,
    apiKey: GeminiConfig.apiKey,
    model: GeminiConfig.model,
  );
});

final chatRepositoryProvider = Provider<ChatRepository>(
  (ref) => ChatRepository(
    ref.watch(localDatabaseProvider.future),
    gemini: ref.watch(geminiChatServiceProvider),
    knowledge: ref.watch(knowledgeRepositoryProvider),
  ),
);

final chatSessionsProvider = FutureProvider<List<ChatSessionSummary>>(
  (ref) => ref.watch(chatRepositoryProvider).sessions(),
);
