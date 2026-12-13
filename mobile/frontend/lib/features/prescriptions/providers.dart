import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_providers.dart';
import '../../core/config/gemini_config.dart';
import '../../core/config/gemini_key.dart';
import '../medications/providers.dart';
import 'data/prescription_image_picker.dart';
import 'data/prescription_models.dart';
import 'data/prescription_ocr_service.dart';
import 'data/prescription_repository.dart';

final prescriptionRepositoryProvider = Provider<PrescriptionRepository>(
  (ref) => PrescriptionRepository(
    ref.watch(localDatabaseProvider.future),
    medications: ref.watch(medicationRepositoryProvider),
    schedules: ref.watch(scheduleRepositoryProvider),
  ),
);

final prescriptionImagePickerProvider = Provider<PrescriptionImagePicker>(
  (ref) => DevicePrescriptionImagePicker(),
);

final prescriptionOcrServiceProvider = Provider<PrescriptionOcrService>((ref) {
  final dio = Dio(
    BaseOptions(
      connectTimeout: GeminiConfig.connectTimeout,
      sendTimeout: GeminiConfig.sendTimeout,
      receiveTimeout: GeminiConfig.receiveTimeout,
    ),
  );
  ref.onDispose(() => dio.close(force: true));
  return PrescriptionOcrService(
    dio: dio,
    apiKey: ref.watch(geminiApiKeyProvider),
    model: GeminiConfig.model,
  );
});

final prescriptionHistoryProvider = FutureProvider<List<PrescriptionSummary>>(
  (ref) => ref.watch(prescriptionRepositoryProvider).list(),
);

final prescriptionDetailsProvider =
    FutureProvider.family<PrescriptionRecord, int>(
      (ref, prescriptionId) =>
          ref.watch(prescriptionRepositoryProvider).get(prescriptionId),
    );
