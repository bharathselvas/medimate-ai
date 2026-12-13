import 'dart:convert';
import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import '../../knowledge/data/knowledge_repository.dart';
import 'chat_errors.dart';
import 'chat_models.dart';
import 'gemini_chat_service.dart';
import 'personal_context.dart';

const _maxHistoryMessages = 20;
const _maxHistoryCharacters = 12000;

class ChatRepository {
  factory ChatRepository(
    Future<AppDatabase> database, {
    required GeminiChatService gemini,
    KnowledgeRepository? knowledge,
  }) => ChatRepository._(database, gemini, knowledge);

  const ChatRepository._(this._database, this._gemini, this._knowledge);

  final Future<AppDatabase> _database;
  final GeminiChatService _gemini;
  final KnowledgeRepository? _knowledge;

  Future<List<ChatSessionSummary>> sessions() async {
    final database = await _database;
    final rows = await (await database.database).rawQuery('''
      SELECT s.*, COUNT(m.id) AS message_count
      FROM chat_sessions s
      LEFT JOIN chat_messages m ON m.session_id = s.id
      WHERE s.is_active = 1
      GROUP BY s.id
      ORDER BY s.updated_at DESC, s.id DESC
    ''');
    return rows.map(_summaryFromRow).toList();
  }

  Future<ChatSessionSummary> createSession({
    String title = 'New conversation',
  }) async {
    final normalizedTitle = _normalizeTitle(title);
    final database = await _database;
    final now = _timestamp();
    final id = await database.transaction((transaction) async {
      return transaction.insert('chat_sessions', {
        'title': normalizedTitle,
        'created_at': now,
        'updated_at': now,
      });
    });
    return (await sessions()).firstWhere((session) => session.id == id);
  }

  Future<ChatSessionSummary> renameSession(int sessionId, String title) async {
    final normalizedTitle = _normalizeTitle(title);
    final database = await _database;
    final changed = await (await database.database).update(
      'chat_sessions',
      {'title': normalizedTitle, 'updated_at': _timestamp()},
      where: 'id = ? AND is_active = 1',
      whereArgs: [sessionId],
    );
    if (changed == 0) _notFound();
    return (await sessions()).firstWhere((session) => session.id == sessionId);
  }

  Future<void> deleteSession(int sessionId) async {
    final database = await _database;
    final changed = await (await database.database).delete(
      'chat_sessions',
      where: 'id = ? AND is_active = 1',
      whereArgs: [sessionId],
    );
    if (changed == 0) _notFound();
  }

  Future<void> clearMessages(int sessionId) async {
    final database = await _database;
    await database.transaction((transaction) async {
      await _sessionInTransaction(transaction, sessionId);
      await transaction.delete(
        'chat_messages',
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      await transaction.update(
        'chat_sessions',
        {'updated_at': _timestamp()},
        where: 'id = ?',
        whereArgs: [sessionId],
      );
    });
  }

  Future<List<ChatMessage>> messages(int sessionId) async {
    final database = await _database;
    return database.transaction((transaction) async {
      await _sessionInTransaction(transaction, sessionId);
      await transaction.update(
        'chat_messages',
        {'processing_status': 'failed'},
        where: "session_id = ? AND role = 'user' AND processing_status = 'pending'",
        whereArgs: [sessionId],
      );
      final rows = await transaction.query(
        'chat_messages',
        where: 'session_id = ?',
        whereArgs: [sessionId],
        orderBy: 'id',
      );
      return rows.map(_messageFromRow).toList();
    });
  }

  Future<ChatTurn> send(
    int sessionId,
    String content, {
    String? clientRequestId,
    PersonalContextSnapshot? personalContext,
    bool personalContextConsent = false,
  }) async {
    final normalizedContent = content.trim();
    if (normalizedContent.isEmpty || normalizedContent.length > 4000) {
      throw const ChatException(
        ChatError.invalidInput,
        'Enter a message between 1 and 4,000 characters.',
      );
    }
    final requestId = clientRequestId ?? _newRequestId();
    final database = await _database;
    final begin = await database.transaction(
      (transaction) => _beginMessage(
        transaction,
        sessionId,
        normalizedContent,
        requestId,
        includePersonalContextHistory: personalContextConsent,
      ),
    );
    if (begin.completedTurn case final completed?) return completed;

    late final ChatGenerationResult generated;
    try {
      final retrieval =
          await _knowledge?.retrieve(normalizedContent) ??
          const KnowledgeRetrievalResult(performed: false, sources: []);
      generated = await _gemini.generateResponse(
        message: normalizedContent,
        history: begin.history,
        retrievalPerformed: retrieval.performed,
        sources: retrieval.sources,
        personalContext: personalContext,
      );
    } on Exception {
      await _markFailed(begin.userMessageId);
      rethrow;
    }
    return _completeMessage(sessionId, begin.userMessageId, generated);
  }

  Future<_BeginMessage> _beginMessage(
    Transaction transaction,
    int sessionId,
    String content,
    String requestId, {
    required bool includePersonalContextHistory,
  }) async {
    await _sessionInTransaction(transaction, sessionId);
    final existing = await transaction.query(
      'chat_messages',
      where: 'session_id = ? AND client_request_id = ?',
      whereArgs: [sessionId, requestId],
      limit: 1,
    );
    int userMessageId;
    if (existing.isNotEmpty) {
      final row = existing.single;
      if (row['content'] != content) {
        throw const ChatException(
          ChatError.requestConflict,
          'This retry identifier is already associated with a different message.',
        );
      }
      userMessageId = row['id']! as int;
      final reply = await _assistantReply(transaction, userMessageId);
      if (reply != null) {
        return _BeginMessage(
          userMessageId: userMessageId,
          history: const [],
          completedTurn: _turnFromRows(row, reply),
        );
      }
      if (row['processing_status'] == 'pending') {
        throw const ChatException(
          ChatError.requestInProgress,
          'This message is already being processed.',
        );
      }
      await transaction.update(
        'chat_messages',
        {'processing_status': 'pending'},
        where: 'id = ?',
        whereArgs: [userMessageId],
      );
    } else {
      userMessageId = await transaction.insert('chat_messages', {
        'session_id': sessionId,
        'role': 'user',
        'content': content,
        'created_at': _timestamp(),
        'client_request_id': requestId,
        'processing_status': 'pending',
        'metadata_json': '{}',
      });
    }

    await transaction.update(
      'chat_sessions',
      {'updated_at': _timestamp()},
      where: 'id = ?',
      whereArgs: [sessionId],
    );
    return _BeginMessage(
      userMessageId: userMessageId,
      history: await _history(
        transaction,
        sessionId,
        userMessageId,
        includePersonalContext: includePersonalContextHistory,
      ),
    );
  }

  Future<List<ChatHistoryMessage>> _history(
    Transaction transaction,
    int sessionId,
    int beforeMessageId, {
    required bool includePersonalContext,
  }) async {
    final rows = await transaction.rawQuery(
      '''
      SELECT id, role, content, reply_to_message_id, metadata_json
      FROM chat_messages
      WHERE session_id = ? AND id < ? AND (
        role = 'assistant' OR
        (role = 'user' AND processing_status = 'completed')
      )
      ORDER BY id DESC
      LIMIT ?
      ''',
      [sessionId, beforeMessageId, _maxHistoryMessages * 2],
    );
    final contextMessageIds = <int>{};
    if (!includePersonalContext) {
      for (final row in rows) {
        if (row['role'] != 'assistant' ||
            !_metadataContainsPersonalContext(
              row['metadata_json']! as String,
            )) {
          continue;
        }
        contextMessageIds.add(row['id']! as int);
        final replyId = row['reply_to_message_id'];
        if (replyId is int) contextMessageIds.add(replyId);
      }
    }
    var remaining = _maxHistoryCharacters;
    final history = <ChatHistoryMessage>[];
    for (final row in rows) {
      if (contextMessageIds.contains(row['id']! as int)) continue;
      if (history.length >= _maxHistoryMessages) break;
      if (remaining <= 0) {
        break;
      }
      var text = row['content']! as String;
      if (text.length > remaining) {
        text = text.substring(text.length - remaining);
      }
      history.add(
        ChatHistoryMessage(role: row['role']! as String, content: text),
      );
      remaining -= text.length;
    }
    return history.reversed.toList();
  }

  Future<ChatTurn> _completeMessage(
    int sessionId,
    int userMessageId,
    ChatGenerationResult generated,
  ) async {
    final database = await _database;
    return database.transaction((transaction) async {
      final userRows = await transaction.query(
        'chat_messages',
        where: "id = ? AND session_id = ? AND role = 'user'",
        whereArgs: [userMessageId, sessionId],
        limit: 1,
      );
      if (userRows.isEmpty) _notFound();
      final user = userRows.single;
      if (user['processing_status'] != 'pending') {
        final existing = await _assistantReply(transaction, userMessageId);
        if (existing != null) return _turnFromRows(user, existing);
        throw const ChatException(
          ChatError.requestConflict,
          'This chat message is no longer available for a response.',
        );
      }
      final assistantId = await transaction.insert('chat_messages', {
        'session_id': sessionId,
        'role': 'assistant',
        'content': generated.content,
        'created_at': _timestamp(),
        'metadata_json': jsonEncode({
          'emergency': generated.emergency,
          'rag_performed': generated.retrievalPerformed,
          'knowledge_base_used': generated.sources.isNotEmpty,
          'knowledge_found': generated.sources.isNotEmpty,
          'personal_context_categories': generated.personalContextCategories,
          'sources': generated.sources
              .map((source) => source.toJson())
              .toList(),
        }),
        'safety_notice': generated.safetyNotice,
        'reply_to_message_id': userMessageId,
      });
      await transaction.update(
        'chat_messages',
        {'processing_status': 'completed'},
        where: 'id = ?',
        whereArgs: [userMessageId],
      );
      final completedUser = Map<String, Object?>.from(user)
        ..['processing_status'] = 'completed';
      await transaction.update(
        'chat_sessions',
        {'updated_at': _timestamp()},
        where: 'id = ?',
        whereArgs: [sessionId],
      );
      final assistantRows = await transaction.query(
        'chat_messages',
        where: 'id = ?',
        whereArgs: [assistantId],
        limit: 1,
      );
      return _turnFromRows(completedUser, assistantRows.single);
    });
  }

  Future<void> _markFailed(int userMessageId) async {
    final database = await _database;
    await (await database.database).update(
      'chat_messages',
      {'processing_status': 'failed'},
      where: "id = ? AND role = 'user' AND processing_status = 'pending'",
      whereArgs: [userMessageId],
    );
  }

  Future<Map<String, Object?>?> _assistantReply(
    Transaction transaction,
    int userMessageId,
  ) async {
    final rows = await transaction.query(
      'chat_messages',
      where: 'reply_to_message_id = ?',
      whereArgs: [userMessageId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.single;
  }

  Future<Map<String, Object?>> _sessionInTransaction(
    Transaction transaction,
    int sessionId,
  ) async {
    final rows = await transaction.query(
      'chat_sessions',
      where: 'id = ? AND is_active = 1',
      whereArgs: [sessionId],
      limit: 1,
    );
    if (rows.isEmpty) _notFound();
    return rows.single;
  }

  static ChatTurn _turnFromRows(
    Map<String, Object?> user,
    Map<String, Object?> assistant,
  ) {
    final userMessage = _messageFromRow(user);
    final assistantMessage = _messageFromRow(assistant);
    return ChatTurn(
      sessionId: userMessage.sessionId,
      userMessage: userMessage,
      assistantMessage: assistantMessage,
    );
  }

  static ChatSessionSummary _summaryFromRow(Map<String, Object?> row) =>
      ChatSessionSummary(
        id: row['id']! as int,
        title: row['title']! as String,
        createdAt: DateTime.parse(row['created_at']! as String).toUtc(),
        updatedAt: DateTime.parse(row['updated_at']! as String).toUtc(),
        isActive: row['is_active'] == 1,
        messageCount: row['message_count']! as int,
      );

  static ChatMessage _messageFromRow(Map<String, Object?> row) {
    final rawMetadata = jsonDecode(row['metadata_json']! as String);
    if (rawMetadata is! Map || rawMetadata.keys.any((key) => key is! String)) {
      throw const ChatException(
        ChatError.invalidResponse,
        'Saved conversation metadata is unreadable.',
      );
    }

    return ChatMessage(
      id: row['id']! as int,
      sessionId: row['session_id']! as int,
      role: row['role']! as String,
      content: row['content']! as String,
      createdAt: DateTime.parse(row['created_at']! as String).toUtc(),
      clientRequestId: row['client_request_id'] as String?,
      processingStatus: row['processing_status'] as String?,
      safetyNotice: row['safety_notice'] as String?,
      metadata: Map<String, Object?>.from(rawMetadata),
    );
  }

  static bool _metadataContainsPersonalContext(String rawMetadata) {
    try {
      final metadata = jsonDecode(rawMetadata);
      if (metadata is! Map) return true;
      final categories = metadata['personal_context_categories'];
      return categories is List && categories.isNotEmpty;
    } on FormatException {
      return true;
    }
  }

  static String _normalizeTitle(String title) {
    final normalized = title.trim();
    if (normalized.isEmpty || normalized.length > 120) {
      throw const ChatException(
        ChatError.invalidInput,
        'Conversation titles must contain 1 to 120 characters.',
      );
    }
    return normalized;
  }

  static String _timestamp() => DateTime.now().toUtc().toIso8601String();

  static String _newRequestId() {
    final bytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  static Never _notFound() => throw const ChatException(
    ChatError.conversationNotFound,
    'This conversation is no longer available.',
  );
}

class _BeginMessage {
  const _BeginMessage({
    required this.userMessageId,
    required this.history,
    this.completedTurn,
  });

  final int userMessageId;
  final List<ChatHistoryMessage> history;
  final ChatTurn? completedTurn;
}
