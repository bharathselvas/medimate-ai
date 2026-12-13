import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../medications/data/medication.dart';
import '../medications/providers.dart';
import 'data/home_repository.dart';
import 'data/dose_event.dart';
import 'data/dose_event_providers.dart';

final homeOverviewProvider = FutureProvider<HomeOverview>((ref) async {
  final results = await Future.wait<dynamic>([
    ref.watch(medicationsProvider.future),
    ref.watch(todayDosesProvider.future),
  ]);
  return HomeOverview(
    medications: results[0] as List<Medication>,
    doses: results[1] as List<DoseEvent>,
  );
});

final todayDosesProvider = FutureProvider<List<DoseEvent>>(
  (ref) => ref.watch(doseEventRepositoryProvider).today(),
);

final doseEventProvider = FutureProvider.family<DoseEvent, int>(
  (ref, eventId) => ref.watch(doseEventRepositoryProvider).get(eventId),
);

final doseHistoryProvider =
    FutureProvider.family<List<DoseEvent>, DoseHistoryQuery>(
      (ref, query) => ref
          .watch(doseEventRepositoryProvider)
          .history(
            medicationId: query.medicationId,
            startDate: query.startDate,
            endDate: query.endDate,
            status: query.status,
          ),
    );

class DoseHistoryQuery {
  const DoseHistoryQuery({
    required this.medicationId,
    this.startDate,
    this.endDate,
    this.status,
  });

  final int medicationId;
  final DateTime? startDate;
  final DateTime? endDate;
  final String? status;

  @override
  bool operator ==(Object other) =>
      other is DoseHistoryQuery &&
      other.medicationId == medicationId &&
      other.startDate == startDate &&
      other.endDate == endDate &&
      other.status == status;

  @override
  int get hashCode => Object.hash(medicationId, startDate, endDate, status);
}
