import 'dart:async';

import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:medimate_ai/features/assistant/data/chat_errors.dart';
import 'package:medimate_ai/features/assistant/data/chat_models.dart';
import 'package:medimate_ai/features/assistant/data/chat_repository.dart';
import 'package:medimate_ai/features/assistant/presentation/assistant_screen.dart';
import 'package:medimate_ai/features/assistant/providers.dart';
import 'package:medimate_ai/features/assistant/data/personal_context.dart';
import 'package:medimate_ai/features/assistant/data/personal_context_consent.dart';
import 'package:medimate_ai/features/assistant/data/personal_context_service.dart';
import 'package:medimate_ai/features/knowledge/data/knowledge_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('empty chat explains privacy and medical safety', (tester) async {
    final repository = _FakeChatRepository();
    await _mount(tester, repository);

    expect(find.text('Ask a health question'), findsOneWidget);
    expect(find.text('Common side effects?'), findsOneWidget);
    expect(find.textContaining('only with your permission'), findsOneWidget);
    expect(find.textContaining('relevant document excerpts'), findsOneWidget);
    expect(find.textContaining('Not for diagnosis'), findsOneWidget);
  });

  testWidgets('shows Gemini Markdown response without source citations', (
    tester,
  ) async {
    final repository = _FakeChatRepository()
      ..nextAssistantMessage = _assistantMessage(
        '## General information\n\nUse **the medicine label** and ask a pharmacist.',
      );
    await _mount(tester, repository);

    await _sendMessage(tester, 'Explain this medical term.');

    expect(repository.sendCalls, 1);
    expect(repository.messagesBySession[20], hasLength(2));
    expect(find.byType(MarkdownBody), findsOneWidget);
    expect(
      find.text('Gemini response · local retrieval not used'),
      findsOneWidget,
    );
    expect(find.textContaining('References'), findsNothing);
    expect(find.textContaining('[1]'), findsNothing);
    expect(repository.requestIds.single, matches(RegExp(r'^[0-9a-f-]{36}$')));
  });

  testWidgets('shows expandable details for retrieved local sources', (
    tester,
  ) async {
    final repository = _FakeChatRepository()
      ..nextAssistantMessage = _assistantMessage(
        'The excerpt describes this medicine.',
        sources: const [
          KnowledgeSource(
            citationId: '1',
            documentId: 2,
            chunkId: 5,
            title: 'Medicine reference',
            sourceName: 'Imported source',
            sourceUrl: 'https://example.org/medicine',
            content: 'A locally stored excerpt.',
            relevance: 0.8,
          ),
        ],
      );
    await _mount(tester, repository);

    await _sendMessage(tester, 'What is this medicine used for?');

    expect(
      find.text('Gemini response · local excerpts supplied (unverified)'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('chat-source-details')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Imported source'), findsOneWidget);
    expect(find.textContaining('A locally stored excerpt.'), findsOneWidget);
    expect(find.textContaining('https://example.org/medicine'), findsOneWidget);
  });

  testWidgets('emergency response has a prominent separate notice', (
    tester,
  ) async {
    final repository = _FakeChatRepository()
      ..nextAssistantMessage = _assistantMessage(
        'Seek emergency medical care now.',
        emergency: true,
        safetyNotice: 'Seek emergency medical care immediately.',
      );
    await _mount(tester, repository);

    await _sendMessage(tester, 'I am having trouble breathing');

    expect(find.byKey(const Key('chat-safety-notice')), findsOneWidget);
    expect(
      find.text('Seek emergency medical care immediately.'),
      findsOneWidget,
    );
    expect(
      find.text('Local emergency guidance · no knowledge-base sources used'),
      findsOneWidget,
    );
    expect(repository.requestIds, hasLength(1));
  });

  testWidgets('failure preserves draft and retry reuses request ID', (
    tester,
  ) async {
    final repository = _FakeChatRepository()
      ..sendFailuresRemaining = 1
      ..nextSendError = const ChatException(
        ChatError.quotaExceeded,
        'Gemini quota or rate limit was reached. Wait before retrying.',
      );
    await _mount(tester, repository);
    const draft = 'What does this medication instruction mean?';
    await tester.enterText(find.byKey(const Key('chat-message-input')), draft);
    await tester.tap(find.byKey(const Key('chat-send-button')));
    await tester.pumpAndSettle();

    expect(find.textContaining('quota or rate limit'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('chat-message-input')))
          .controller!
          .text,
      draft,
    );
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(repository.requestIds, hasLength(2));
    expect(repository.requestIds.first, repository.requestIds.last);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('chat-message-input')))
          .controller!
          .text,
      isEmpty,
    );
  });

  testWidgets('personal record sharing requires affirmative consent', (
    tester,
  ) async {
    final repository = _FakeChatRepository();
    await _mount(
      tester,
      repository,
      contextService: _unavailableContextService(),
    );
    await tester.enterText(
      find.byKey(const Key('chat-message-input')),
      'What medicines am I taking?',
    );
    await tester.tap(find.byKey(const Key('chat-send-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Share selected health records?'), findsOneWidget);
    expect(find.textContaining('current medication records'), findsOneWidget);
    await tester.tap(find.byKey(const Key('personal-context-accept')));
    await tester.pumpAndSettle();

    expect(repository.sendCalls, 1);
    expect(repository.lastPersonalContext?.shared, isTrue);
    expect(
      repository.lastPersonalContext?.sections.single.status,
      PersonalContextStatus.unavailable,
    );
    expect(repository.lastPersonalContextConsent, isTrue);
    expect(await const PersonalContextConsentStore().isEnabled(), isTrue);

    await tester.tap(find.byKey(const Key('personal-context-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('personal-context-sharing-toggle')));
    await tester.pumpAndSettle();
    expect(await const PersonalContextConsentStore().isEnabled(), isFalse);
  });

  testWidgets('declining personal context keeps general chat available', (
    tester,
  ) async {
    final repository = _FakeChatRepository();
    await _mount(
      tester,
      repository,
      contextService: _unavailableContextService(),
    );
    await tester.enterText(
      find.byKey(const Key('chat-message-input')),
      'What medicines am I taking?',
    );
    await tester.tap(find.byKey(const Key('chat-send-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const Key('personal-context-decline')));
    await tester.pumpAndSettle();

    expect(repository.sendCalls, 1);
    expect(repository.lastPersonalContext?.shared, isFalse);
    expect(
      repository.lastPersonalContext?.sections.single.status,
      PersonalContextStatus.notShared,
    );
    expect(repository.lastPersonalContextConsent, isFalse);
    expect(await const PersonalContextConsentStore().isEnabled(), isFalse);
  });

  testWidgets('duplicate sends are blocked while a request is pending', (
    tester,
  ) async {
    final repository = _FakeChatRepository()..sendGate = Completer<void>();
    await _mount(tester, repository);
    await tester.enterText(
      find.byKey(const Key('chat-message-input')),
      'Question to send once',
    );
    await tester.tap(find.byKey(const Key('chat-send-button')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('chat-send-button')));
    await tester.pump();

    expect(repository.sendCalls, 1);
    expect(find.byKey(const Key('chat-typing-indicator')), findsOneWidget);

    repository.sendGate!.complete();
    await tester.pumpAndSettle();
    expect(repository.sendCalls, 1);
  });

  testWidgets('history restores conversations and new chat retains old ones', (
    tester,
  ) async {
    final existing = _session(4, 'Earlier conversation');
    final repository = _FakeChatRepository(
      sessions: [existing],
      messagesBySession: {
        4: [_userMessage(4, 'Older question')],
      },
    );
    await _mount(tester, repository);

    await tester.tap(find.byTooltip('Conversation history'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Earlier conversation'));
    await tester.pumpAndSettle();
    expect(find.text('Older question'), findsOneWidget);

    await tester.tap(find.byTooltip('New conversation'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Conversation history'));
    await tester.pumpAndSettle();
    expect(find.text('Earlier conversation'), findsWidgets);
    expect(find.text('New conversation'), findsWidgets);
  });

  testWidgets('renames and deletes conversations only after confirmation', (
    tester,
  ) async {
    final repository = _FakeChatRepository(
      sessions: [_session(4, 'Old title')],
    );
    await _mount(tester, repository);

    await tester.tap(find.byTooltip('Conversation history'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Conversation options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('chat-rename-input')),
      'New title',
    );
    await tester.tap(find.text('Save title'));
    await tester.pumpAndSettle();
    expect(repository.savedSessions.single.title, 'New title');

    await tester.tap(find.byTooltip('Conversation history'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Conversation options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-delete-confirm')));
    await tester.pumpAndSettle();
    expect(repository.savedSessions, isEmpty);
  });

  testWidgets('clear history requires confirmation', (tester) async {
    final repository = _FakeChatRepository(
      sessions: [_session(4, 'Conversation')],
      messagesBySession: {
        4: [_userMessage(4, 'Saved question')],
      },
    );
    await _mount(tester, repository);
    await tester.tap(find.byTooltip('Conversation history'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Conversation'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Clear conversation history'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-clear-confirm')));
    await tester.pumpAndSettle();

    expect(repository.messagesBySession[4], isEmpty);
    expect(find.text('Saved question'), findsNothing);
  });
}

Future<void> _mount(
  WidgetTester tester,
  _FakeChatRepository repository, {
  PersonalContextService? contextService,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        chatRepositoryProvider.overrideWithValue(repository),
        if (contextService != null)
          personalContextServiceProvider.overrideWithValue(contextService),
      ],
      child: const MaterialApp(home: AssistantScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

PersonalContextService _unavailableContextService() {
  return _UnavailablePersonalContextService();
}

class _UnavailablePersonalContextService implements PersonalContextService {
  @override
  Future<PersonalContextSnapshot> prepare(
    PersonalContextSelection selection, {
    required bool sharingAllowed,
  }) async => PersonalContextSnapshot(
    shared: sharingAllowed,
    sections: [
      for (final category in selection.categories)
        PersonalContextSection(
          kind: category,
          status: sharingAllowed
              ? PersonalContextStatus.unavailable
              : PersonalContextStatus.notShared,
        ),
    ],
  );
}

Future<void> _sendMessage(WidgetTester tester, String message) async {
  await tester.enterText(find.byKey(const Key('chat-message-input')), message);
  await tester.tap(find.byKey(const Key('chat-send-button')));
  await tester.pumpAndSettle();
}

ChatSessionSummary _session(int id, String title) {
  final now = DateTime.utc(2026, 12, 8, 3);
  return ChatSessionSummary(
    id: id,
    title: title,
    createdAt: now,
    updatedAt: now,
    isActive: true,
    messageCount: 1,
  );
}

ChatMessage _userMessage(int sessionId, String content) => ChatMessage(
  id: 101,
  sessionId: sessionId,
  role: 'user',
  content: content,
  createdAt: DateTime.utc(2026, 12, 8, 3),
  metadata: const {},
);

ChatMessage _assistantMessage(
  String content, {
  bool emergency = false,
  String? safetyNotice,
  List<KnowledgeSource> sources = const [],
  bool ragPerformed = false,
}) => ChatMessage(
  id: 102,
  sessionId: 1,
  role: 'assistant',
  content: content,
  createdAt: DateTime.utc(2026, 12, 8, 3, 1),
  metadata: {
    'emergency': emergency,
    'rag_performed': ragPerformed,
    'knowledge_base_used': sources.isNotEmpty,
    'knowledge_found': sources.isNotEmpty,
    'sources': sources.map((source) => source.toJson()).toList(),
  },
  safetyNotice: safetyNotice,
);

class _FakeChatRepository implements ChatRepository {
  _FakeChatRepository({
    List<ChatSessionSummary> sessions = const [],
    Map<int, List<ChatMessage>> messagesBySession = const {},
  }) : savedSessions = [...sessions],
       messagesBySession = {...messagesBySession};

  final List<ChatSessionSummary> savedSessions;
  final Map<int, List<ChatMessage>> messagesBySession;
  final List<String?> requestIds = [];
  int sendCalls = 0;
  PersonalContextSnapshot? lastPersonalContext;
  bool? lastPersonalContextConsent;
  int _nextSessionId = 20;
  int _nextMessageId = 200;
  int sendFailuresRemaining = 0;
  Object nextSendError = const ChatException(
    ChatError.providerUnavailable,
    'Request failed',
  );
  Completer<void>? sendGate;
  ChatMessage nextAssistantMessage = _assistantMessage(
    'Answer returned by Gemini.',
  );

  @override
  Future<List<ChatSessionSummary>> sessions() async => [...savedSessions];

  @override
  Future<ChatSessionSummary> createSession({
    String title = 'New conversation',
  }) async {
    final session = _session(_nextSessionId++, title);
    savedSessions.insert(0, session);
    messagesBySession[session.id] = [];
    return session;
  }

  @override
  Future<ChatSessionSummary> renameSession(int sessionId, String title) async {
    final index = savedSessions.indexWhere(
      (session) => session.id == sessionId,
    );
    if (index < 0) {
      throw const ChatException(
        ChatError.conversationNotFound,
        'This conversation is no longer available.',
      );
    }
    final previous = savedSessions[index];
    final updated = ChatSessionSummary(
      id: previous.id,
      title: title.trim(),
      createdAt: previous.createdAt,
      updatedAt: DateTime.now().toUtc(),
      messageCount: previous.messageCount,
    );
    savedSessions[index] = updated;
    return updated;
  }

  @override
  Future<void> deleteSession(int sessionId) async {
    savedSessions.removeWhere((session) => session.id == sessionId);
    messagesBySession.remove(sessionId);
  }

  @override
  Future<void> clearMessages(int sessionId) async {
    messagesBySession[sessionId] = [];
  }

  @override
  Future<List<ChatMessage>> messages(int sessionId) async {
    final messages = messagesBySession[sessionId];
    if (messages == null) {
      throw const ChatException(
        ChatError.conversationNotFound,
        'This conversation is no longer available.',
      );
    }
    return [...messages];
  }

  @override
  Future<ChatTurn> send(
    int sessionId,
    String content, {
    String? clientRequestId,
    PersonalContextSnapshot? personalContext,
    bool personalContextConsent = false,
  }) async {
    sendCalls++;
    lastPersonalContext = personalContext;
    lastPersonalContextConsent = personalContextConsent;
    requestIds.add(clientRequestId);
    if (sendGate case final gate?) await gate.future;
    if (sendFailuresRemaining > 0) {
      sendFailuresRemaining--;
      throw nextSendError;
    }
    final userMessage = ChatMessage(
      id: _nextMessageId++,
      sessionId: sessionId,
      role: 'user',
      content: content,
      createdAt: DateTime.utc(2026, 12, 8, 3),
      metadata: const {},
      clientRequestId: clientRequestId,
      processingStatus: 'completed',
    );
    final assistantMessage = ChatMessage(
      id: _nextMessageId++,
      sessionId: sessionId,
      role: 'assistant',
      content: nextAssistantMessage.content,
      createdAt: DateTime.utc(2026, 12, 8, 3, 1),
      metadata: nextAssistantMessage.metadata,
      safetyNotice: nextAssistantMessage.safetyNotice,
    );
    messagesBySession[sessionId] = [
      ...?messagesBySession[sessionId],
      userMessage,
      assistantMessage,
    ];
    return ChatTurn(
      sessionId: sessionId,
      userMessage: userMessage,
      assistantMessage: assistantMessage,
    );
  }
}
