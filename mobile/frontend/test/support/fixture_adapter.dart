import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

class FixtureResponse {
  const FixtureResponse(this.body, {this.statusCode = 200});

  final Object? body;
  final int statusCode;
}

class FixtureRequest {
  const FixtureRequest({
    required this.method,
    required this.path,
    required this.queryParameters,
    required this.data,
  });

  final String method;
  final String path;
  final Map<String, dynamic> queryParameters;
  final Object? data;
}

class FixtureAdapter implements HttpClientAdapter {
  FixtureAdapter(
    this.responses, {
    this.methodResponses = const {},
    this.responseGates = const {},
  });

  final Map<String, FixtureResponse> responses;
  final Map<String, FixtureResponse> methodResponses;
  final Map<String, Future<void>> responseGates;
  final List<String> paths = [];
  final List<String> methods = [];
  final List<FixtureRequest> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    paths.add(path);
    methods.add(options.method);
    final requestData = switch (options.data) {
      final String value => _decodeJson(value),
      final data => data,
    };
    requests.add(
      FixtureRequest(
        method: options.method,
        path: path,
        queryParameters: Map<String, dynamic>.from(options.queryParameters),
        data: requestData,
      ),
    );
    await responseGates['${options.method} $path'];
    final fixture =
        methodResponses['${options.method} $path'] ??
        responses.entries
            .where((entry) => path.endsWith(entry.key))
            .map((entry) => entry.value)
            .firstOrNull;
    final response =
        fixture ??
        const FixtureResponse({
          'error': {'code': 'not_found', 'message': 'Fixture not found'},
        }, statusCode: 404);
    return ResponseBody.fromString(
      jsonEncode(response.body),
      response.statusCode,
      headers: const {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}

  Object? _decodeJson(String value) {
    try {
      return jsonDecode(value);
    } on FormatException {
      return value;
    }
  }
}

Dio fixtureDio(Map<String, FixtureResponse> responses) {
  final dio = Dio(
    BaseOptions(
      baseUrl: 'https://fixture.test',
      connectTimeout: const Duration(seconds: 1),
      receiveTimeout: const Duration(seconds: 1),
    ),
  );
  dio.httpClientAdapter = FixtureAdapter(responses);
  return dio;
}
