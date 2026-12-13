import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/gemini_config.dart';
import '../../core/config/gemini_key.dart';
import '../../core/database/database_providers.dart';
import '../home/data/dose_event_providers.dart';
import '../knowledge/providers.dart';
import '../medications/providers.dart';
import '../profile/data/profile_repository.dart';
import 'data/chat_models.dart';
import 'data/chat_repository.dart';
import 'data/gemini_chat_service.dart';
import 'data/personal_context_consent.dart';
import 'data/personal_context_service.dart';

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
    apiKey: ref.watch(geminiApiKeyProvider),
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

final personalContextServiceProvider = Provider<PersonalContextService>((ref) {
  final database = ref.watch(localDatabaseProvider.future);
  return PersonalContextService(
    profile: ProfileRepository(database),
    medications: ref.watch(medicationRepositoryProvider),
    schedules: ref.watch(scheduleRepositoryProvider),
    doses: ref.watch(doseEventRepositoryProvider),
  );
});

final personalContextConsentStoreProvider =
    Provider<PersonalContextConsentStore>(
      (ref) => const PersonalContextConsentStore(),
    );

final chatSessionsProvider = FutureProvider<List<ChatSessionSummary>>(
  (ref) => ref.watch(chatRepositoryProvider).sessions(),
);
