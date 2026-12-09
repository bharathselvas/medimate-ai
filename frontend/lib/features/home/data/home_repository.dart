import '../../medications/data/medication.dart';
import 'dose_event.dart';

class HomeOverview {
  const HomeOverview({required this.medications, required this.doses});

  final List<Medication> medications;
  final List<DoseEvent> doses;

  int get activeMedicationCount =>
      medications.where((item) => item.status == 'active').length;
  int get takenDoseCount =>
      doses.where((item) => item.status == 'taken').length;
  int get skippedDoseCount =>
      doses.where((item) => item.status == 'skipped').length;
  int get missedDoseCount =>
      doses.where((item) => item.status == 'missed').length;
  int get pendingDoseCount =>
      doses.where((item) => item.status == 'scheduled').length;
  int get resolvedDoseCount =>
      takenDoseCount + skippedDoseCount + missedDoseCount;
  double? get adherenceRate =>
      resolvedDoseCount == 0 ? null : takenDoseCount / resolvedDoseCount;
  DoseEvent? get nextUpcomingDose {
    final now = DateTime.now().toUtc();
    for (final dose in doses) {
      if (dose.status == 'scheduled' && dose.scheduledAt.toUtc().isAfter(now)) {
        return dose;
      }
    }
    return null;
  }
}
