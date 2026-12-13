import '../../knowledge/data/knowledge_repository.dart';

class ChatSessionSummary {
  const ChatSessionSummary({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.messageCount,
    this.isActive = true,
  });

  final int id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int messageCount;
  final bool isActive;
}

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.sessionId,
    required this.role,
    required this.content,
    required this.createdAt,
    required this.metadata,
    this.clientRequestId,
    this.processingStatus,
    this.safetyNotice,
  });

  final int id;
  final int sessionId;
  final String role;
  final String content;
  final DateTime createdAt;
  final String? clientRequestId;
  final String? processingStatus;
  final String? safetyNotice;
  final Map<String, Object?> metadata;

  bool get isEmergency => metadata['emergency'] == true;
  bool get ragPerformed => metadata['rag_performed'] == true;
  bool get knowledgeFound => sources.isNotEmpty;
  List<KnowledgeSource> get sources {
    final rawSources = metadata['sources'];
    if (rawSources is! List) return const [];
    return rawSources
        .whereType<Map>()
        .where((source) => source.keys.every((key) => key is String))
        .map(
          (source) =>
              KnowledgeSource.fromJson(Map<String, Object?>.from(source)),
        )
        .toList();
  }
}

class ChatTurn {
  const ChatTurn({
    required this.sessionId,
    required this.userMessage,
    required this.assistantMessage,
  });

  final int sessionId;
  final ChatMessage userMessage;
  final ChatMessage assistantMessage;
  DateTime get createdAt => assistantMessage.createdAt;
}

class ChatGenerationResult {
  const ChatGenerationResult({
    required this.content,
    this.safetyNotice,
    this.emergency = false,
    this.retrievalPerformed = false,
    this.sources = const [],
    this.personalContextCategories = const [],
  });

  final String content;
  final String? safetyNotice;
  final bool emergency;
  final bool retrievalPerformed;
  final List<KnowledgeSource> sources;
  final List<String> personalContextCategories;
}
