import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../home/providers.dart';
import '../../safety/providers.dart';
import '../providers.dart';

void refreshLocalMedicationViews(WidgetRef ref, {int? medicationId}) {
  ref
    ..invalidate(medicationsProvider)
    ..invalidate(lowStockProvider)
    ..invalidate(homeOverviewProvider)
    ..invalidate(todayDosesProvider)
    ..invalidate(doseHistoryProvider);
  if (medicationId != null) {
    ref
      ..invalidate(medicationProvider(medicationId))
      ..invalidate(medicationDetailsProvider(medicationId));
  }
}

void refreshMedicationViews(WidgetRef ref, {int? medicationId}) {
  ref
    ..invalidate(medicationsProvider)
    ..invalidate(lowStockProvider)
    ..invalidate(homeOverviewProvider)
    ..invalidate(todayDosesProvider)
    ..invalidate(safetyAssessmentProvider);
  if (medicationId != null) {
    ref
      ..invalidate(medicationProvider(medicationId))
      ..invalidate(medicationDetailsProvider(medicationId));
  }
}
