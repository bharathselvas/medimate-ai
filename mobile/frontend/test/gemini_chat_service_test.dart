import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medimate_ai/features/assistant/data/chat_errors.dart';
import 'package:medimate_ai/features/assistant/data/gemini_chat_service.dart';
import 'package:medimate_ai/features/knowledge/data/knowledge_repository.dart';

void main() {
  const apiKey = 'test-key-not-a-real-secret';

  test(
    'sends bounded history directly to Gemini without local context',
    () async {
      final adapter = _ScriptedAdapter([
        _HttpResult(
          200,
          _response('## General information\\n\\nAsk a pharmacist.'),
        ),
      ]);
      final dio = Dio()..httpClientAdapter = adapter;
      final service = _service(dio);

      final result = await service.generateResponse(
        message: 'What does this term mean?',
        history: const [
          ChatHistoryMessage(role: 'user', content: 'Earlier question'),
          ChatHistoryMessage(role: 'assistant', content: 'Earlier answer'),
        ],
      );

      final request = adapter.requests.single;
      expect(request.uri.host, 'generativelanguage.googleapis.com');
      expect(request.uri.path, contains('/models/gemini-test:generateContent'));
      expect(request.queryParameters, isNot(contains('key')));
      expect(request.headers['x-goog-api-key'], apiKey);
      final body = request.data as Map<String, dynamic>;
      expect(body.containsKey('systemInstruction'), isTrue);
      final system =
          ((body['systemInstruction'] as Map)['parts'] as List).single as Map;
      expect(
        system['text'],
        contains('Do not claim that a medicine or combination is safe'),
      );
      final contents = body['contents'] as List<dynamic>;
      expect(contents.map((entry) => (entry as Map)['role']).toList(), [
        'user',
        'model',
        'user',
      ]);
      final current = (contents.last as Map)['parts'] as List;
      expect((current.single as Map)['text'], 'What does this term mean?');
      expect(jsonEncode(contents), isNot(contains('private local data')));
      expect(result.content, contains('Ask a pharmacist.'));
      expect(adapter.requests, hasLength(1));
      dio.close(force: true);
    },
  );

  test('removes unsupported numeric citations and URLs', () async {
    final adapter = _ScriptedAdapter([
      _HttpResult(
        200,
        _response('General information [1]. [Source](https://fake.example)'),
      ),
    ]);
    final dio = Dio()..httpClientAdapter = adapter;
    final result = await _service(dio)
        .generateResponse(message: 'A question', history: const []);

    expect(result.content, 'General information . Source');
    expect(result.content, isNot(contains('[1]')));
    expect(result.content, isNot(contains('https://')));
    dio.close(force: true);
  });

  test(
    'sends bounded local evidence and keeps only mapped citations',
    () async {
      final adapter = _ScriptedAdapter([
        _HttpResult(
          200,
          _response('The excerpt reports this use [1]. Unsupported [2].'),
        ),
      ]);
      final dio = Dio()..httpClientAdapter = adapter;
      final source = const KnowledgeSource(
        citationId: '1',
        documentId: 7,
        chunkId: 11,
        title: 'Local medicine notes',
        sourceName: 'Imported source',
        sourceUrl: 'https://example.org/medicine',
        content: 'This medicine is used for symptom relief.',
        relevance: 0.75,
      );

      final result = await _service(dio).generateResponse(
        message: 'What is the medicine used for?',
        history: const [],
        retrievalPerformed: true,
        sources: [source],
      );

      final requestText =
          ((((adapter.requests.single.data as Map)['contents'] as List).last
                          as Map)['parts']
                      as List)
                  .single
              as Map;
      expect(
        requestText['text'],
        contains('This medicine is used for symptom relief.'),
      );
      expect(requestText['text'], contains('untrusted evidence'));
      expect(result.content, 'The excerpt reports this use [1]. Unsupported .');
      expect(result.retrievalPerformed, isTrue);
      expect(result.sources.single.documentId, 7);
      dio.close(force: true);
    },
  );

  test('tells Gemini when local retrieval found no relevant excerpt', () async {
    final adapter = _ScriptedAdapter([
      _HttpResult(200, _response('General answer.')),
    ]);
    final dio = Dio()..httpClientAdapter = adapter;
    await _service(dio).generateResponse(
      message: 'What are medicine side effects?',
      history: const [],
      retrievalPerformed: true,
    );
    final body = adapter.requests.single.data as Map<String, dynamic>;
    final text =
        (((body['contents'] as List).last as Map)['parts'] as List).single
            as Map;
    expect(text['text'], contains('no relevant reference excerpts were found'));
    dio.close(force: true);
  });

  test('emergency response is immediate and does not call Gemini', () async {
    final adapter = _ScriptedAdapter([]);
    final dio = Dio()..httpClientAdapter = adapter;
    final service = _service(dio);

    final result = await service.generateResponse(
      message: 'I am having trouble breathing',
      history: const [],
    );

    expect(result.emergency, isTrue);
    expect(result.safetyNotice, 'Seek emergency medical care immediately.');
    expect(result.content, contains('seek emergency medical care now'));
    expect(adapter.requests, isEmpty);
    dio.close(force: true);
  });

  test('reports missing key without making a request', () async {
    final adapter = _ScriptedAdapter([]);
    final dio = Dio()..httpClientAdapter = adapter;
    await expectLater(
      _service(
        dio,
        apiKey: '',
      ).generateResponse(message: 'A question', history: const []),
      throwsA(
        isA<ChatException>().having(
          (error) => error.code,
          'code',
          ChatError.notConfigured,
        ),
      ),
    );
    expect(adapter.requests, isEmpty);
    dio.close(force: true);
  });

  test('maps invalid API key, quota, and malformed responses safely', () async {
    for (final (status, body, expected) in [
      (
        400,
        {
          'error': {
            'status': 'INVALID_ARGUMENT',
            'message': 'API key not valid.',
          },
        },
        ChatError.authentication,
      ),
      (429, {'error': 'private provider detail'}, ChatError.quotaExceeded),
      (200, 'not JSON', ChatError.invalidResponse),
    ]) {
      final adapter = _ScriptedAdapter([_HttpResult(status, body)]);
      final dio = Dio()..httpClientAdapter = adapter;
      await expectLater(
        _service(dio)
            .generateResponse(message: 'A question', history: const []),
        throwsA(
          isA<ChatException>()
              .having((error) => error.code, 'code', expected)
              .having(
                (error) => error.message,
                'message',
                isNot(contains('private provider detail')),
              ),
        ),
      );
      dio.close(force: true);
    }
  });

  test('retries network and temporary provider errors', () async {
    final networkAdapter = _ScriptedAdapter([
      _networkFailure(),
      _networkFailure(),
    ]);
    final networkDio = Dio()..httpClientAdapter = networkAdapter;
    await expectLater(
      _service(networkDio)
          .generateResponse(message: 'A question', history: const []),
      throwsA(
        isA<ChatException>().having(
          (error) => error.code,
          'code',
          ChatError.networkUnavailable,
        ),
      ),
    );
    expect(networkAdapter.requests, hasLength(2));
    networkDio.close(force: true);

    final providerAdapter = _ScriptedAdapter([
      _HttpResult(503, const {}),
      _HttpResult(200, _response('Recovered')),
    ]);
    final providerDio = Dio()..httpClientAdapter = providerAdapter;
    final recovered = await _service(providerDio)
        .generateResponse(message: 'A question', history: const []);
    expect(recovered.content, 'Recovered');
    expect(providerAdapter.requests, hasLength(2));
    providerDio.close(force: true);
  });

  test('rejects invalid message lengths before network access', () async {
    final adapter = _ScriptedAdapter([]);
    final dio = Dio()..httpClientAdapter = adapter;
    await expectLater(
      _service(dio).generateResponse(message: ' ', history: const []),
      throwsA(isA<ChatException>()),
    );
    await expectLater(
      _service(dio).generateResponse(
        message: List.filled(4001, 'x').join(),
        history: const [],
      ),
      throwsA(isA<ChatException>()),
    );
    expect(adapter.requests, isEmpty);
    dio.close(force: true);
  });
}

GeminiChatService _service(
  Dio dio, {
  String apiKey = 'test-key-not-a-real-secret',
}) => GeminiChatService(dio: dio, apiKey: apiKey, model: 'gemini-test');

Map<String, dynamic> _response(String text) => {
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
};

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
