import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:medimate_ai/features/prescriptions/data/prescription_ocr_errors.dart';
import 'package:medimate_ai/features/prescriptions/data/prescription_image_preparer.dart';
import 'package:medimate_ai/features/prescriptions/data/prescription_ocr_models.dart';
import 'package:medimate_ai/features/prescriptions/data/prescription_ocr_service.dart';

void main() {
  const apiKey = 'test-key-not-a-real-secret';
  final image = Uint8List.fromList(
    img.encodePng(img.Image(width: 2, height: 2)),
  );
  final extractionJson = jsonEncode({
    'raw_text': 'Medicine A 10 mg, Medicine B',
    'doctor_name': 'Dr Example',
    'prescription_date': '2026-03-04',
    'healthcare_facility': null,
    'ambiguous_fields': <String>[],
    'medicines': [
      {
        'medicine_name': 'Medicine A',
        'brand_name': 'Brand A',
        'generic_name': null,
        'active_ingredients': [
          {'name': 'Ingredient A', 'amount': '10 mg'},
        ],
        'strength': '10 mg',
        'dosage': '1',
        'dosage_unit': 'tablet',
        'dosage_form': 'tablet',
        'route': 'oral',
        'frequency': 'Once daily',
        'duration_days': null,
        'duration_text': 'for 5 days',
        'timing': 'at bedtime',
        'food_instructions': 'after food',
        'route_text': 'by mouth',
        'source_text': 'Medicine A 10 mg once daily',
        'instructions': null,
        'extraction_confidence': 0.9,
        'ambiguous_fields': <String>[],
      },
      {
        'medicine_name': 'Medicine B',
        'brand_name': null,
        'generic_name': null,
        'active_ingredients': null,
        'strength': 'unclear',
        'dosage': null,
        'dosage_unit': null,
        'dosage_form': null,
        'route': null,
        'frequency': null,
        'duration_days': null,
        'duration_text': null,
        'timing': null,
        'food_instructions': null,
        'route_text': null,
        'source_text': null,
        'instructions': null,
        'extraction_confidence': 0.4,
        'ambiguous_fields': ['strength'],
      },
    ],
  });

  test('maps malformed provider response to a safe invalid response', () async {
    final adapter = _ScriptedAdapter([const _HttpResult(200, 'not JSON')]);
    final dio = Dio()..httpClientAdapter = adapter;
    final service = PrescriptionOcrService(
      dio: dio,
      apiKey: apiKey,
      model: 'gemini-test',
    );
    await expectLater(
      service.extract(image),
      throwsA(
        isA<PrescriptionOcrException>().having(
          (error) => error.code,
          'code',
          PrescriptionOcrError.invalidResponse,
        ),
      ),
    );
    dio.close(force: true);
  });

  test('sends image directly to Gemini as structured JSON request', () async {
    final adapter = _ScriptedAdapter([
      _HttpResult(200, _response(extractionJson)),
    ]);
    final dio = Dio()..httpClientAdapter = adapter;
    final service = PrescriptionOcrService(
      dio: dio,
      apiKey: apiKey,
      model: 'gemini-test',
    );

    final result = await service.extract(image);

    expect(adapter.requests, hasLength(1));
    final request = adapter.requests.single;
    expect(request.uri.host, 'generativelanguage.googleapis.com');
    expect(request.uri.path, contains('/models/gemini-test:generateContent'));
    expect(request.queryParameters, isEmpty);
    expect(
      request.headers.entries
          .singleWhere((entry) => entry.key.toLowerCase() == 'x-goog-api-key')
          .value,
      apiKey,
    );
    final body = request.data as Map<String, dynamic>;
    final generation = body['generationConfig'] as Map<String, dynamic>;
    expect(generation['responseMimeType'], 'application/json');
    expect(generation['temperature'], 0);
    final contents = body['contents'] as List<dynamic>;
    final parts = (contents.single as Map)['parts'] as List<dynamic>;
    final imagePart = parts.cast<Map>().singleWhere(
      (part) => part.containsKey('inlineData'),
    );
    expect(imagePart['inlineData'], {
      'mimeType': 'image/png',
      'data': base64Encode(image),
    });
    expect(result.medicines, hasLength(2));
    expect(result.medicines.first.dosageForm, 'tablet');
    expect(result.medicines.first.brandName, 'Brand A');
    expect(result.medicines.first.durationText, 'for 5 days');
    expect(result.medicines.first.foodInstructions, 'after food');
    expect(result.medicines.first.sourceText, 'Medicine A 10 mg once daily');
    expect(
      result.medicines.first.toDatabaseValues()['verification_status'],
      'needs_review',
    );
    expect(result.medicines[1].strength, isNull);
    expect(result.medicines[1].ambiguousFields, contains('strength'));
    expect(result.medicines[1].durationDays, isNull);
    expect(result.rawText, 'Medicine A 10 mg, Medicine B');
    expect(request.uri.host, isNot('localhost'));
    dio.close(force: true);
  });

  test('parses fenced JSON and preserves unknown fields as null', () {
    final extraction = PrescriptionExtraction.parseGeminiText(
      '```json\n$extractionJson\n```',
    );
    expect(extraction.medicines, hasLength(2));
    expect(extraction.medicines[1].strength, isNull);
    expect(extraction.medicines[1].dosage, isNull);
    expect(extraction.prescriptionDate, DateTime(2026, 3, 4));
  });

  test('rejects malformed JSON and ignores additional properties', () {
    expect(
      () => PrescriptionExtraction.parseGeminiText('not JSON'),
      throwsA(
        isA<PrescriptionOcrException>().having(
          (error) => error.code,
          'code',
          PrescriptionOcrError.invalidResponse,
        ),
      ),
    );
    final invalid = extractionJson.replaceFirst(
      '"medicine_name":"Medicine A"',
      '"medicine_name":"Medicine A","schedule_time":"08:00"',
    );
    final parsed = PrescriptionExtraction.parseGeminiText(invalid);
    expect(parsed.medicines.first.medicineName, 'Medicine A');
  });

  test(
    'keeps malformed medicine entries and marks invalid fields uncertain',
    () {
      final parsed = PrescriptionExtraction.parseGeminiText(
        jsonEncode({
          'raw_text': 'Medicine A',
          'medicines': [
            {
              'medicine_name': 42,
              'strength': ['not', 'text'],
              'duration_days': 5.5,
              'unexpected': true,
            },
            'Partly readable medicine line',
          ],
        }),
      );
      expect(parsed.medicines, hasLength(2));
      expect(parsed.medicines.first.medicineName, isNull);
      expect(parsed.medicines.first.strength, isNull);
      expect(parsed.medicines.first.durationDays, isNull);
      expect(parsed.medicines.first.ambiguousFields, contains('medicine_name'));
      expect(parsed.medicines.last.sourceText, 'Partly readable medicine line');
      expect(parsed.medicines.last.ambiguousFields, contains('medicine_name'));
    },
  );

  test(
    'image preparation validates format and detects supported MIME types',
    () async {
      final jpeg = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 2, height: 2)),
      );
      expect(PrescriptionImagePreparer.detectMimeType(image), 'image/png');
      expect(PrescriptionImagePreparer.detectMimeType(jpeg), 'image/jpeg');
      final prepared = await PrescriptionImagePreparer().prepare(jpeg);
      expect(prepared.mimeType, 'image/jpeg');
      expect(prepared.bytes, jpeg);

      final wideImage = Uint8List.fromList(
        img.encodePng(img.Image(width: 5001, height: 3)),
      );
      final originalWideImage = Uint8List.fromList(wideImage);
      final resized = await PrescriptionImagePreparer().prepare(wideImage);
      final decodedResize = img.decodeJpg(resized.bytes);
      expect(resized.mimeType, 'image/jpeg');
      expect(decodedResize!.width, 5000);
      expect(wideImage, orderedEquals(originalWideImage));

      await expectLater(
        PrescriptionImagePreparer().prepare(
          Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
        ),
        throwsA(isA<PrescriptionImagePreparationException>()),
      );
    },
  );

  test(
    'maps invalid key and quota responses without provider details',
    () async {
      for (final (status, body, expected) in [
        (403, {'error': 'private'}, PrescriptionOcrError.authentication),
        (
          400,
          {
            'error': {
              'status': 'INVALID_ARGUMENT',
              'message': 'API key not valid.',
            },
          },
          PrescriptionOcrError.authentication,
        ),
        (429, {'error': 'private'}, PrescriptionOcrError.quotaExceeded),
      ]) {
        final adapter = _ScriptedAdapter([_HttpResult(status, body)]);
        final dio = Dio()..httpClientAdapter = adapter;
        final service = PrescriptionOcrService(
          dio: dio,
          apiKey: apiKey,
          model: 'gemini-test',
        );
        await expectLater(
          service.extract(image),
          throwsA(
            isA<PrescriptionOcrException>().having(
              (error) => error.code,
              'code',
              expected,
            ),
          ),
        );
        expect(adapter.requests, hasLength(1));
        dio.close(force: true);
      }
    },
  );

  test(
    'maps missing model, blocked content, and empty responses safely',
    () async {
      for (final (body, status, expected) in [
        (
          {
            'error': {'status': 'NOT_FOUND', 'message': 'model missing'},
          },
          404,
          PrescriptionOcrError.modelUnavailable,
        ),
        (
          {
            'promptFeedback': {'blockReason': 'SAFETY'},
            'candidates': <Object>[],
          },
          200,
          PrescriptionOcrError.blocked,
        ),
        ({'candidates': <Object>[]}, 200, PrescriptionOcrError.emptyResponse),
        (
          {
            'candidates': [
              {
                'finishReason': 'MAX_TOKENS',
                'content': {
                  'parts': [
                    {'text': '{}'},
                  ],
                },
              },
            ],
          },
          200,
          PrescriptionOcrError.responseTruncated,
        ),
      ]) {
        final adapter = _ScriptedAdapter([_HttpResult(status, body)]);
        final dio = Dio()..httpClientAdapter = adapter;
        final service = PrescriptionOcrService(
          dio: dio,
          apiKey: apiKey,
          model: 'gemini-test',
        );
        await expectLater(
          service.extract(image),
          throwsA(
            isA<PrescriptionOcrException>().having(
              (error) => error.code,
              'code',
              expected,
            ),
          ),
        );
        dio.close(force: true);
      }
    },
  );

  test('retries network failures and reports a safe network error', () async {
    final adapter = _ScriptedAdapter([
      DioException(
        requestOptions: RequestOptions(path: '/'),
        type: DioExceptionType.connectionError,
      ),
      DioException(
        requestOptions: RequestOptions(path: '/'),
        type: DioExceptionType.connectionError,
      ),
    ]);
    final dio = Dio()..httpClientAdapter = adapter;
    final service = PrescriptionOcrService(
      dio: dio,
      apiKey: apiKey,
      model: 'gemini-test',
    );

    await expectLater(
      service.extract(image),
      throwsA(
        isA<PrescriptionOcrException>().having(
          (error) => error.code,
          'code',
          PrescriptionOcrError.networkUnavailable,
        ),
      ),
    );
    expect(adapter.requests, hasLength(2));
    dio.close(force: true);
  });

  test('does not make a request when the demo API key is missing', () async {
    final adapter = _ScriptedAdapter([]);
    final dio = Dio()..httpClientAdapter = adapter;
    final service = PrescriptionOcrService(
      dio: dio,
      apiKey: '',
      model: 'gemini-test',
    );
    await expectLater(
      service.extract(image),
      throwsA(
        isA<PrescriptionOcrException>().having(
          (error) => error.code,
          'code',
          PrescriptionOcrError.notConfigured,
        ),
      ),
    );
    expect(adapter.requests, isEmpty);
    dio.close(force: true);
  });

  test(
    'rejects unsupported and oversized images before network access',
    () async {
      final adapter = _ScriptedAdapter([]);
      final dio = Dio()..httpClientAdapter = adapter;
      final service = PrescriptionOcrService(
        dio: dio,
        apiKey: apiKey,
        model: 'gemini-test',
      );
      for (final invalidImage in [
        Uint8List.fromList([1, 2, 3]),
        Uint8List(10 * 1024 * 1024 + 1),
      ]) {
        await expectLater(
          service.extract(invalidImage),
          throwsA(
            isA<PrescriptionOcrException>().having(
              (error) => error.code,
              'code',
              PrescriptionOcrError.invalidImage,
            ),
          ),
        );
      }
      expect(adapter.requests, isEmpty);
      dio.close(force: true);
    },
  );
}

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
