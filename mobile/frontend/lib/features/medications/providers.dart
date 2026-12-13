import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_providers.dart';
import '../home/data/dose_event_providers.dart';
import 'data/medication.dart';
import 'data/medication_management_models.dart';
import 'data/medication_related_repository.dart';
import 'data/medication_repository.dart';
import 'data/schedule_repository.dart';
import 'data/stock_repository.dart';

final medicationRepositoryProvider = Provider<MedicationRepository>(
  (ref) => MedicationRepository(ref.watch(localDatabaseProvider.future)),
);

final medicationRelatedRepositoryProvider =
    Provider<MedicationRelatedRepository>((ref) {
      final dio = Dio(
        BaseOptions(
          baseUrl: rxNormApiBaseUrl,
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
          sendTimeout: const Duration(seconds: 8),
          responseType: ResponseType.json,
        ),
      );
      ref.onDispose(() => dio.close(force: true));
      return MedicationRelatedRepository(
        ref.watch(localDatabaseProvider.future),
        dio,
      );
    });

final scheduleRepositoryProvider = Provider<ScheduleRepository>(
  (ref) => ScheduleRepository(ref.watch(localDatabaseProvider.future)),
);

final stockRepositoryProvider = Provider<StockRepository>(
  (ref) => StockRepository(ref.watch(localDatabaseProvider.future)),
);

final medicationsProvider = FutureProvider<List<Medication>>(
  (ref) => ref.watch(medicationRepositoryProvider).list(),
);

final lowStockProvider = FutureProvider<List<MedicationStock>>(
  (ref) => ref.watch(stockRepositoryProvider).lowStock(),
);

final medicationProvider = FutureProvider.family<Medication, int>(
  (ref, medicationId) =>
      ref.watch(medicationRepositoryProvider).get(medicationId),
);

final medicationDetailsProvider = FutureProvider.family<MedicationDetails, int>(
  (ref, medicationId) async {
    final details = await ref
        .watch(medicationRepositoryProvider)
        .details(medicationId);
    final identity = await ref
        .watch(medicationRelatedRepositoryProvider)
        .savedIdentity(medicationId);
    final schedules = await ref
        .watch(scheduleRepositoryProvider)
        .forMedication(medicationId);
    final doseEvents = await ref
        .watch(doseEventRepositoryProvider)
        .history(medicationId: medicationId);
    final stockRepository = ref.watch(stockRepositoryProvider);
    final stock = await stockRepository.get(medicationId);
    final stockTransactions = await stockRepository.transactions(medicationId);
    return details.copyWith(
      schedules: schedules,
      doseEvents: doseEvents,
      stock: stock,
      stockTransactions: stockTransactions,
      identity: identity,
      relatedFeaturesAvailable: true,
    );
  },
);
