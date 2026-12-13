import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medimate_ai/core/database/app_database.dart';
import 'package:medimate_ai/features/assistant/data/chat_errors.dart';
import 'package:medimate_ai/features/assistant/data/chat_repository.dart';
import 'package:medimate_ai/features/assistant/data/gemini_chat_service.dart';
import 'package:medimate_ai/features/assistant/data/personal_context.dart';
import 'package:medimate_ai/features/knowledge/data/knowledge_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory directory;
  late AppDatabase database;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('chat-repository-test-');
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}/medimate.sqlite',
    );
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  test(
    'schema v8 creates conversations with cascading message relationships',
    () async {
      final db = await database.database;
      expect(await db.getVersion(), appDatabaseVersion);
      final foreignKeys = await db.rawQuery('PRAGMA foreign_key_check');
      expect(foreignKeys, isEmpty);

      final repository = _repository(
        database,
        _ScriptedAdapter([]),
        apiKey: '',
      );
      final session = await repository.createSession(title: 'Medication notes');
      final requestId = 'c0d8d5d9-95da-40f8-89cf-011d92f3773a';
      await expectLater(
        repository.send(
          session.id,
          'A saved question',
          clientRequestId: requestId,
        ),
        throwsA(
          isA<ChatException>().having(
            (error) => error.code,
            'code',
            ChatError.notConfigured,
          ),
        ),
      );
      expect(
        (await db.query('chat_messages')).single['processing_status'],
        'failed',
      );
      await repository.deleteSession(session.id);
      expect(await db.query('chat_messages'), isEmpty);
      expect(await db.query('chat_sessions'), isEmpty);
    },
  );

  test('v6 migration preserves app data and creates local chat and knowledge tables', () async {
    final oldPath = '${directory.path}/version-six.sqlite';
    final oldDatabase = await databaseFactoryFfi.openDatabase(
      oldPath,
      options: OpenDatabaseOptions(
        version: 6,
        onCreate: (db, version) async {
          await db.execute(
            'CREATE TABLE profile (id INTEGER PRIMARY KEY, full_name TEXT)',
          );
          await db.insert('profile', {'id': 1, 'full_name': 'Existing person'});
          await db.execute(
            'CREATE TABLE medications (id INTEGER PRIMARY KEY, medicine_name TEXT)',
          );
          await db.insert('medications', {
            'id': 13,
            'medicine_name': 'Existing medication',
          });
        },
      ),
    );
    await oldDatabase.close();

    final upgraded = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: oldPath,
    );
    addTearDown(upgraded.close);
    final db = await upgraded.database;
    expect(await db.getVersion(), appDatabaseVersion);
    expect((await db.query('profile')).single['full_name'], 'Existing person');
    expect(
      (await db.query('medications')).single['medicine_name'],
      'Existing medication',
    );
    expect(await db.query('chat_sessions'), isEmpty);
    expect(await db.query('chat_messages'), isEmpty);
    expect(await db.query('knowledge_documents'), isEmpty);
    expect(await db.query('knowledge_chunks'), isEmpty);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  test(
    'creates, retrieves, renames, clears, and deletes conversations',
    () async {
      final repository = _repository(database, _ScriptedAdapter([]));
      final first = await repository.createSession(title: 'First');
      final second = await repository.createSession();
      var listed = await repository.sessions();
      expect(
        listed.map((session) => session.title),
        containsAll(['First', 'New conversation']),
      );

      final renamed = await repository.renameSession(first.id, 'Renamed');
      expect(renamed.title, 'Renamed');
      await expectLater(
        repository.renameSession(first.id, ' '),
        throwsA(isA<ChatException>()),
      );

      final adapter = _ScriptedAdapter([_success('Saved reply')]);
      final sendingRepository = _repository(database, adapter);
      final turn = await sendingRepository.send(
        first.id,
        'Saved question',
        clientRequestId: '4e85ef40-1185-49f4-a41f-f8b2c88a7424',
      );
      expect(turn.userMessage.content, 'Saved question');
      expect((await repository.messages(first.id)), hasLength(2));
      listed = await repository.sessions();
      expect(listed.first.messageCount, 2);

      await repository.clearMessages(first.id);
      expect(await repository.messages(first.id), isEmpty);
      expect(
        (await repository.sessions()).firstWhere((s) => s.id == first.id).title,
        'Renamed',
      );
      await repository.deleteSession(first.id);
      expect(
        (await repository.sessions()).map((s) => s.id),
        isNot(contains(first.id)),
      );
      await expectLater(
        repository.messages(first.id),
        throwsA(isA<ChatException>()),
      );
      expect(
        (await repository.sessions()).any((session) => session.id == second.id),
        isTrue,
      );
    },
  );

  test(
    'persists ordered messages across repository reinitialization',
    () async {
      final adapter = _ScriptedAdapter([
        _success('First assistant response'),
        _success('Second assistant response'),
      ]);
      final repository = _repository(database, adapter);
      final session = await repository.createSession();
      await repository.send(
        session.id,
        'First user message',
        clientRequestId: '11111111-1111-4111-8111-111111111111',
      );
      await repository.send(
        session.id,
        'Second user message',
        clientRequestId: '22222222-2222-4222-8222-222222222222',
      );

      final secondContents =
          (adapter.requests.last.data as Map<String, dynamic>)['contents']
              as List<dynamic>;
      expect(secondContents.map((entry) => (entry as Map)['role']).toList(), [
        'user',
        'model',
        'user',
      ]);
      await database.close();
      database = await AppDatabase.open(
        factory: databaseFactoryFfi,
        databasePath: '${directory.path}/medimate.sqlite',
      );
      final restored = _repository(database, _ScriptedAdapter([]));
      final messages = await restored.messages(session.id);
      expect(messages.map((message) => message.content), [
        'First user message',
        'First assistant response',
        'Second user message',
        'Second assistant response',
      ]);
      expect((await restored.sessions()).single.messageCount, 4);
      expect(messages[0].processingStatus, 'completed');
      expect(messages[1].metadata['knowledge_base_used'], isFalse);
      expect(messages[1].metadata['sources'], isEmpty);
    },
  );

  test('failed request retries same message without duplicate turns', () async {
    final adapter = _ScriptedAdapter([
      _networkFailure(),
      _networkFailure(),
      _success('Recovered response'),
    ]);
    final repository = _repository(database, adapter);
    final session = await repository.createSession();
    const requestId = '33333333-3333-4333-8333-333333333333';
    await expectLater(
      repository.send(
        session.id,
        'Retry this message',
        clientRequestId: requestId,
      ),
      throwsA(
        isA<ChatException>().having(
          (error) => error.code,
          'code',
          ChatError.networkUnavailable,
        ),
      ),
    );
    final failed = (await repository.messages(session.id)).single;
    expect(failed.processingStatus, 'failed');
    expect(failed.clientRequestId, requestId);

    final turn = await repository.send(
      session.id,
      'Retry this message',
      clientRequestId: requestId,
    );
    expect(turn.userMessage.id, failed.id);
    expect(turn.userMessage.processingStatus, 'completed');
    expect(turn.assistantMessage.content, 'Recovered response');
    expect(await repository.messages(session.id), hasLength(2));

    final repeated = await repository.send(
      session.id,
      'Retry this message',
      clientRequestId: requestId,
    );
    expect(repeated.assistantMessage.id, turn.assistantMessage.id);
    expect(adapter.requests, hasLength(3));
    expect((await repository.sessions()).single.messageCount, 2);
  });

  test(
    'uses local excerpts for Gemini and persists valid source references',
    () async {
      final knowledge = KnowledgeRepository(Future.value(database));
      await knowledge.importText(
        fileName: 'acetaminophen.md',
        bytes: utf8.encode(
          '# Acetaminophen\nAcetaminophen is used to relieve pain and reduce fever.',
        ),
        sourceName: 'Imported medicine reference',
        sourceUrl: 'https://example.org/acetaminophen',
      );
      final adapter = _ScriptedAdapter([
        _success('The excerpt says this may relieve pain [1]. [9]'),
      ]);
      final repository = _repository(database, adapter, knowledge: knowledge);
      final session = await repository.createSession();

      final turn = await repository.send(
        session.id,
        'What is acetaminophen used for?',
        clientRequestId: '66666666-6666-4666-8666-666666666666',
      );

      final options = adapter.requests.single;
      expect(options.uri.host, 'generativelanguage.googleapis.com');
      expect(options.uri.host, isNot(contains('localhost')));
      final body = options.data as Map<String, dynamic>;
      final contents = body['contents'] as List<dynamic>;
      final sentText =
          (((contents.last as Map)['parts'] as List).single as Map)['text']
              as String;
      expect(sentText, contains('Acetaminophen is used to relieve pain'));
      expect(sentText, contains('https://example.org/acetaminophen'));
      expect(turn.assistantMessage.content, contains('[1]'));
      expect(turn.assistantMessage.content, isNot(contains('[9]')));
      expect(turn.assistantMessage.ragPerformed, isTrue);
      expect(turn.assistantMessage.knowledgeFound, isTrue);
      expect(
        turn.assistantMessage.sources.single.sourceName,
        'Imported medicine reference',
      );
      expect(
        (await repository.messages(session.id)).last.sources.single.content,
        contains('reduce fever'),
      );
    },
  );

  test('sends only selected personal context with explicit consent', () async {
    final adapter = _ScriptedAdapter([
      _success('Your current record says so.'),
    ]);
    final repository = _repository(database, adapter);
    final session = await repository.createSession();
    final snapshot = PersonalContextSnapshot(
      shared: true,
      sections: [
        const PersonalContextSection(
          kind: PersonalContextKind.medications,
          status: PersonalContextStatus.available,
          records: [
            {'name': 'Recorded medicine', 'status': 'active'},
          ],
        ),
        const PersonalContextSection(
          kind: PersonalContextKind.allergies,
          status: PersonalContextStatus.empty,
        ),
      ],
    );

    final turn = await repository.send(
      session.id,
      'What medicines am I taking?',
      clientRequestId: '77777777-7777-4777-8777-777777777777',
      personalContext: snapshot,
      personalContextConsent: true,
    );
    final body = adapter.requests.single.data as Map<String, dynamic>;
    final parts =
        (((body['contents'] as List).last as Map)['parts'] as List<dynamic>);
    final sentText = parts.map((part) => (part as Map)['text']).join('\n');
    expect(sentText, contains('Recorded medicine'));
    expect(sentText, contains('"status":"empty"'));
    expect(sentText, isNot(contains('unrelated record')));
    expect(turn.assistantMessage.metadata['personal_context_categories'], [
      'medications',
      'allergies',
    ]);
  });

  test('revoked consent excludes prior context-backed chat turns', () async {
    final adapter = _ScriptedAdapter([
      _success('The local record lists Secret Medicine.'),
      _success('Here is general information.'),
    ]);
    final repository = _repository(database, adapter);
    final session = await repository.createSession();
    final snapshot = PersonalContextSnapshot(
      shared: true,
      sections: [
        const PersonalContextSection(
          kind: PersonalContextKind.medications,
          status: PersonalContextStatus.available,
          records: [
            {'name': 'Secret Medicine', 'status': 'active'},
          ],
        ),
      ],
    );
    await repository.send(
      session.id,
      'What medicines am I taking?',
      clientRequestId: '88888888-8888-4888-8888-888888888888',
      personalContext: snapshot,
      personalContextConsent: true,
    );
    await repository.send(
      session.id,
      'Tell me general information.',
      clientRequestId: '99999999-9999-4999-8999-999999999999',
      personalContextConsent: false,
    );

    final secondBody = adapter.requests.last.data as Map<String, dynamic>;
    final sentText = (secondBody['contents'] as List)
        .map(
          (entry) =>
              (((entry as Map)['parts'] as List).single as Map)['text']
                  as String,
        )
        .join('\n');
    expect(sentText, isNot(contains('Secret Medicine')));
    expect(
      (await repository.messages(session.id))
          .where((message) => message.role == 'assistant')
          .first
          .metadata['personal_context_categories'],
      ['medications'],
    );
  });

  test(
    'request id conflicts and stale pending requests recover as retryable',
    () async {
      final repository = _repository(database, _ScriptedAdapter([]));
      final session = await repository.createSession();
      const requestId = '44444444-4444-4444-8444-444444444444';
      await expectLater(
        repository.send(
          session.id,
          'Initial message',
          clientRequestId: requestId,
        ),
        throwsA(isA<ChatException>()),
      );
      await expectLater(
        repository.send(
          session.id,
          'Different content',
          clientRequestId: requestId,
        ),
        throwsA(
          isA<ChatException>().having(
            (error) => error.code,
            'code',
            ChatError.requestConflict,
          ),
        ),
      );

      final db = await database.database;
      final pendingId = await db.insert('chat_messages', {
        'session_id': session.id,
        'role': 'user',
        'content': 'Interrupted message',
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'client_request_id': '55555555-5555-4555-8555-555555555555',
        'processing_status': 'pending',
        'metadata_json': '{}',
      });
      final restoredMessages = await repository.messages(session.id);
      expect(
        restoredMessages
            .singleWhere((message) => message.id == pendingId)
            .processingStatus,
        'failed',
      );
    },
  );
}

ChatRepository _repository(
  AppDatabase database,
  _ScriptedAdapter adapter, {
  String apiKey = 'test-key-not-a-real-secret',
  KnowledgeRepository? knowledge,
}) {
  final dio = Dio()..httpClientAdapter = adapter;
  return ChatRepository(
    Future.value(database),
    gemini: GeminiChatService(dio: dio, apiKey: apiKey, model: 'gemini-test'),
    knowledge: knowledge,
  );
}

_HttpResult _success(String text) => _HttpResult(200, {
  'candidates': [
    {
      'finishReason': 'STOP',
      'content': {
        'parts': [
          {'text': text},
        ],
      },
    },
  ],
});

DioException _networkFailure() => DioException(
  requestOptions: RequestOptions(path: '/'),
  type: DioExceptionType.connectionError,
);

class _HttpResult {
  const _HttpResult(this.statusCode, this.body);

  final int statusCode;
  final Object body;
}

class _ScriptedAdapter implements HttpClientAdapter {
  _ScriptedAdapter(this.results);

  final List<Object> results;
  final requests = <RequestOptions>[];
  var _index = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final result = results[_index++];
    if (result is DioException) throw result;
    final http = result as _HttpResult;
    return ResponseBody.fromString(
      jsonEncode(http.body),
      http.statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
