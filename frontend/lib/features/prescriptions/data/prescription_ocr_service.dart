import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../../core/config/gemini_config.dart';
import 'prescription_ocr_errors.dart';
import 'prescription_image_preparer.dart';
import 'prescription_ocr_models.dart';

const _maxAttempts = 2;
const _transientStatuses = {408, 500, 502, 503, 504};
const _placeholderKeys = {
  'your-gemini-api-key',
  'your_api_key',
  'replace-me',
  'changeme',
};

const _extractionPrompt = '''
Transcribe this prescription image only. Do not validate the prescription,
diagnose, or give medical advice.

Create one medicines entry for every visible medicine. Keep each entry tied
to its own visible text; do not merge neighboring medicines. Transcribe the
medicine name, brand, strength, dosage, dosage form, route, frequency,
duration, timing, food directions, and instructions only when they are
visible. Keep brand and generic names separate. Do not infer a generic name,
active ingredient, route, strength, dose, duration, timing, or schedule from
general medicine knowledge.

Use source_text for the exact medicine-line text when readable. Use
duration_text for the duration as written. Set duration_days only when an
explicit number of days is written; do not convert weeks or months. Use
timing only for explicit timing words (for example, "at bedtime"), not an
inferred clock time. Put before/after/with-food wording in food_instructions
only when explicitly present. Preserve the exact route wording in route_text;
use route only for one of the supported route categories.

For any absent field, return null. For any unclear or uncertain field, return
null and list its field name in that medicine's ambiguous_fields. Never guess
handwriting or silently omit a partially readable medicine. Preserve all
visible prescription text in raw_text and report prescription-level
uncertainty in the top-level ambiguous_fields. Do not create reminder
weekdays or clock times. This transcription is AI-extracted, unverified, and
must be checked against the image by the user.
''';

class PrescriptionOcrService {
  factory PrescriptionOcrService({
    required Dio dio,
    required String apiKey,
    required String model,
  }) => PrescriptionOcrService._(dio, apiKey, model);

  const PrescriptionOcrService._(this._dio, this._apiKey, this._model);

  final Dio _dio;
  final String _apiKey;
  final String _model;
  final PrescriptionImagePreparer _imagePreparer =
      const PrescriptionImagePreparer();

  Future<PrescriptionExtraction> extract(Uint8List imageBytes) async {
    final normalizedKey = _apiKey.trim();
    if (normalizedKey.isEmpty ||
        _placeholderKeys.contains(normalizedKey.toLowerCase())) {
      throw const PrescriptionOcrException(
        PrescriptionOcrError.notConfigured,
        'Prescription OCR is not configured. Set GEMINI_API_KEY for this demo build.',
      );
    }
    if (imageBytes.isEmpty || imageBytes.length > maxPrescriptionImageBytes) {
      throw const PrescriptionOcrException(
        PrescriptionOcrError.invalidImage,
        'Choose a readable JPEG, PNG, or WEBP image no larger than 25 MB.',
      );
    }
    final model = _model.trim();
    if (model.isEmpty || model.contains('/')) {
      throw const PrescriptionOcrException(
        PrescriptionOcrError.modelUnavailable,
        'The configured Gemini model is invalid. Check GEMINI_MODEL.',
      );
    }
    late final PreparedPrescriptionImage preparedImage;
    try {
      preparedImage = await _imagePreparer.prepare(imageBytes);
    } on PrescriptionImagePreparationException catch (error) {
      throw PrescriptionOcrException(
        PrescriptionOcrError.invalidImage,
        error.message,
      );
    }

    final request = <String, Object?>{
      'contents': [
        {
          'parts': [
            {'text': _extractionPrompt},
            {
              'inlineData': {
                'mimeType': preparedImage.mimeType,
                'data': base64Encode(preparedImage.bytes),
              },
            },
          ],
        },
      ],
      'generationConfig': {
        'responseMimeType': 'application/json',
        'responseSchema': _responseSchema,
        'temperature': 0,
        'maxOutputTokens': 8192,
      },
    };

    for (var attempt = 0; attempt < _maxAttempts; attempt++) {
      try {
        final response = await _dio.post<Object?>(
          '${GeminiConfig.apiBaseUrl}/models/$model:generateContent',
          data: request,
          options: Options(
            contentType: Headers.jsonContentType,
            responseType: ResponseType.plain,
            validateStatus: (_) => true,
            headers: {'x-goog-api-key': normalizedKey},
          ),
        );
        final statusCode = response.statusCode ?? 0;
        if (statusCode == 200) {
          return _parseResponse(_decodeResponse(response.data));
        }
        if (statusCode == 401 || statusCode == 403) {
          throw const PrescriptionOcrException(
            PrescriptionOcrError.authentication,
            'Gemini rejected the demo API key. Check GEMINI_API_KEY and API access.',
          );
        }
        if (statusCode == 400 && _isInvalidApiKey(response.data)) {
          throw const PrescriptionOcrException(
            PrescriptionOcrError.authentication,
            'Gemini rejected the demo API key. Check GEMINI_API_KEY and API access.',
          );
        }
        if (statusCode == 429) {
          throw const PrescriptionOcrException(
            PrescriptionOcrError.quotaExceeded,
            'Gemini quota or rate limit was reached. Wait before retrying.',
          );
        }
        if (statusCode == 404 || _isModelUnavailable(response.data)) {
          throw const PrescriptionOcrException(
            PrescriptionOcrError.modelUnavailable,
            'The configured Gemini model is unavailable for this API. Check GEMINI_MODEL and API access.',
          );
        }
        if (statusCode == 413) {
          throw const PrescriptionOcrException(
            PrescriptionOcrError.invalidImage,
            'The image is too large for Gemini. Choose a smaller or compressed image.',
          );
        }
        if (_transientStatuses.contains(statusCode)) {
          if (attempt + 1 < _maxAttempts) {
            await Future<void>.delayed(const Duration(milliseconds: 250));
            continue;
          }
          throw const PrescriptionOcrException(
            PrescriptionOcrError.providerUnavailable,
            'Gemini is temporarily unavailable. Try again later.',
          );
        }
        throw const PrescriptionOcrException(
          PrescriptionOcrError.requestRejected,
          'Gemini rejected the OCR request. Check the model configuration and try again.',
        );
      } on PrescriptionOcrException {
        rethrow;
      } on DioException catch (error) {
        final isTimeout = {
          DioExceptionType.connectionTimeout,
          DioExceptionType.sendTimeout,
          DioExceptionType.receiveTimeout,
        }.contains(error.type);
        final isNetworkFailure =
            error.type == DioExceptionType.connectionError ||
            error.type == DioExceptionType.unknown;
        if ((isTimeout || isNetworkFailure) && attempt + 1 < _maxAttempts) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
          continue;
        }
        if (isTimeout) {
          throw const PrescriptionOcrException(
            PrescriptionOcrError.timedOut,
            'Gemini took too long to respond. Check your connection and retry.',
          );
        }
        if (isNetworkFailure) {
          throw const PrescriptionOcrException(
            PrescriptionOcrError.networkUnavailable,
            'Could not reach Gemini. Check your internet connection and retry.',
          );
        }
        throw const PrescriptionOcrException(
          PrescriptionOcrError.providerUnavailable,
          'Gemini is temporarily unavailable. Try again later.',
        );
      }
    }
    throw const PrescriptionOcrException(
      PrescriptionOcrError.providerUnavailable,
      'Gemini is temporarily unavailable. Try again later.',
    );
  }

  static Object? _decodeResponse(Object? value) {
    if (value is! String) return value;
    try {
      return jsonDecode(value);
    } on FormatException {
      throw const PrescriptionOcrException(
        PrescriptionOcrError.invalidResponse,
        'Gemini returned an unreadable response. Retry OCR.',
      );
    }
  }

  static bool _isInvalidApiKey(Object? value) {
    final decoded = _decodeResponse(value);
    if (decoded is! Map || decoded['error'] is! Map) return false;
    final error = decoded['error'] as Map;
    final status = error['status'];
    final message = error['message'];
    if (status is String && status.toUpperCase() == 'API_KEY_INVALID') {
      return true;
    }
    if (message is! String) return false;
    final normalized = message.toLowerCase();
    return normalized.contains('api key') &&
        (normalized.contains('not valid') || normalized.contains('invalid'));
  }

  static bool _isModelUnavailable(Object? value) {
    try {
      final decoded = _decodeResponse(value);
      if (decoded is! Map || decoded['error'] is! Map) return false;
      final error = decoded['error'] as Map;
      final status = error['status'];
      final message = error['message'];
      return status is String &&
              {'NOT_FOUND', 'MODEL_NOT_FOUND'}.contains(status.toUpperCase()) ||
          message is String &&
              message.toLowerCase().contains('model') &&
              (message.toLowerCase().contains('not found') ||
                  message.toLowerCase().contains('not supported'));
    } on PrescriptionOcrException {
      return false;
    }
  }

  static PrescriptionExtraction _parseResponse(Object? value) {
    if (value is! Map || value.keys.any((key) => key is! String)) {
      throw const PrescriptionOcrException(
        PrescriptionOcrError.invalidResponse,
        'Gemini returned an unreadable response. Retry OCR.',
      );
    }
    final response = Map<String, dynamic>.from(value);
    final promptFeedback = response['promptFeedback'];
    if (promptFeedback is Map &&
        promptFeedback['blockReason'] is String &&
        promptFeedback['blockReason'] != 'BLOCK_REASON_UNSPECIFIED') {
      throw const PrescriptionOcrException(
        PrescriptionOcrError.blocked,
        'Gemini could not process this image. Check that it is a prescription and retry.',
      );
    }
    final candidates = response['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      throw const PrescriptionOcrException(
        PrescriptionOcrError.emptyResponse,
        'Gemini did not return prescription text. Check the image and retry.',
      );
    }
    if (candidates.first is! Map ||
        (candidates.first as Map).keys.any((key) => key is! String)) {
      throw const PrescriptionOcrException(
        PrescriptionOcrError.invalidResponse,
        'Gemini returned an unreadable response. Retry OCR.',
      );
    }
    final candidate = Map<String, dynamic>.from(candidates.first as Map);
    final finishReason = candidate['finishReason'];
    if (finishReason is String &&
        {
          'SAFETY',
          'BLOCKLIST',
          'PROHIBITED_CONTENT',
          'SPII',
        }.contains(finishReason)) {
      throw const PrescriptionOcrException(
        PrescriptionOcrError.blocked,
        'Gemini could not process this image. Check that it is a prescription and retry.',
      );
    }
    if (finishReason == 'MAX_TOKENS') {
      throw const PrescriptionOcrException(
        PrescriptionOcrError.responseTruncated,
        'The prescription is too long to transcribe in one response. Try a closer image of fewer medicines.',
      );
    }
    if (finishReason is String &&
        finishReason.isNotEmpty &&
        finishReason != 'STOP') {
      throw const PrescriptionOcrException(
        PrescriptionOcrError.invalidResponse,
        'Gemini could not complete the extraction. Retry with a clearer image.',
      );
    }
    final content = candidate['content'];
    if (content is! Map || content['parts'] is! List) {
      throw const PrescriptionOcrException(
        PrescriptionOcrError.invalidResponse,
        'Gemini returned an incomplete response. Retry OCR.',
      );
    }
    final parts = content['parts'] as List;
    final text = parts
        .whereType<Map>()
        .map((part) => part['text'])
        .whereType<String>()
        .join('\n')
        .trim();
    if (text.isEmpty) {
      throw const PrescriptionOcrException(
        PrescriptionOcrError.invalidResponse,
        'Gemini returned no readable prescription text. Check the image and retry.',
      );
    }
    final extraction = PrescriptionExtraction.parseGeminiText(text);
    if (extraction.rawText.trim().isEmpty && extraction.medicines.isEmpty) {
      throw const PrescriptionOcrException(
        PrescriptionOcrError.unreadablePrescription,
        'No readable prescription details were found. Try a clearer image or enter details manually.',
      );
    }
    return extraction;
  }

  static const _responseSchema = {
    'type': 'OBJECT',
    'properties': {
      'raw_text': {'type': 'STRING'},
      'doctor_name': {'type': 'STRING', 'nullable': true},
      'prescription_date': {'type': 'STRING', 'nullable': true},
      'healthcare_facility': {'type': 'STRING', 'nullable': true},
      'ambiguous_fields': {
        'type': 'ARRAY',
        'items': {
          'type': 'STRING',
          'enum': ['doctor_name', 'prescription_date', 'healthcare_facility'],
        },
      },
      'medicines': {
        'type': 'ARRAY',
        'items': {
          'type': 'OBJECT',
          'properties': {
            'medicine_name': {'type': 'STRING', 'nullable': true},
            'brand_name': {'type': 'STRING', 'nullable': true},
            'generic_name': {'type': 'STRING', 'nullable': true},
            'active_ingredients': {
              'type': 'ARRAY',
              'nullable': true,
              'items': {
                'type': 'OBJECT',
                'properties': {
                  'name': {'type': 'STRING'},
                  'amount': {'type': 'STRING', 'nullable': true},
                },
                'required': ['name', 'amount'],
              },
            },
            'strength': {'type': 'STRING', 'nullable': true},
            'dosage': {'type': 'STRING', 'nullable': true},
            'dosage_unit': {'type': 'STRING', 'nullable': true},
            'dosage_form': {'type': 'STRING', 'nullable': true},
            'route': {
              'type': 'STRING',
              'nullable': true,
              'enum': ['oral', 'topical', 'inhalation', 'injection', 'other'],
            },
            'frequency': {'type': 'STRING', 'nullable': true},
            'duration_days': {'type': 'INTEGER', 'nullable': true},
            'duration_text': {'type': 'STRING', 'nullable': true},
            'timing': {'type': 'STRING', 'nullable': true},
            'food_instructions': {'type': 'STRING', 'nullable': true},
            'route_text': {'type': 'STRING', 'nullable': true},
            'instructions': {'type': 'STRING', 'nullable': true},
            'source_text': {'type': 'STRING', 'nullable': true},
            'extraction_confidence': {'type': 'NUMBER', 'nullable': true},
            'ambiguous_fields': {
              'type': 'ARRAY',
              'items': {
                'type': 'STRING',
                'enum': [
                  'medicine_name',
                  'brand_name',
                  'generic_name',
                  'active_ingredients',
                  'strength',
                  'dosage',
                  'dosage_unit',
                  'dosage_form',
                  'route',
                  'frequency',
                  'duration_days',
                  'duration_text',
                  'timing',
                  'food_instructions',
                  'route_text',
                  'instructions',
                  'source_text',
                ],
              },
            },
          },
          'required': [
            'medicine_name',
            'brand_name',
            'generic_name',
            'active_ingredients',
            'strength',
            'dosage',
            'dosage_unit',
            'dosage_form',
            'route',
            'frequency',
            'duration_days',
            'duration_text',
            'timing',
            'food_instructions',
            'route_text',
            'instructions',
            'source_text',
            'extraction_confidence',
            'ambiguous_fields',
          ],
        },
      },
    },
    'required': [
      'raw_text',
      'doctor_name',
      'prescription_date',
      'healthcare_facility',
      'ambiguous_fields',
      'medicines',
    ],
  };
}
