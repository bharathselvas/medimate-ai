import 'package:sqflite/sqflite.dart';

Future<void> cancelFutureScheduledDoseEvents(
  Transaction transaction, {
  required String recordedAt,
  int? medicationId,
  int? scheduleId,
}) async {
  if ((medicationId == null) == (scheduleId == null)) {
    throw ArgumentError('Provide exactly one dose cancellation scope.');
  }
  final scope = medicationId == null ? 'schedule_id = ?' : 'medication_id = ?';
  final scopeId = medicationId ?? scheduleId!;
  final rows = await transaction.query(
    'dose_events',
    columns: ['id'],
    where:
        '$scope AND status = ? AND cancelled_at IS NULL AND scheduled_at > ?',
    whereArgs: [scopeId, 'scheduled', recordedAt],
  );
  if (rows.isEmpty) return;
  await transaction.update(
    'dose_events',
    {'cancelled_at': recordedAt, 'updated_at': recordedAt},
    where:
        '$scope AND status = ? AND cancelled_at IS NULL AND scheduled_at > ?',
    whereArgs: [scopeId, 'scheduled', recordedAt],
  );
  for (final row in rows) {
    await transaction.insert('dose_event_status_history', {
      'dose_event_id': row['id'],
      'previous_status': 'scheduled',
      'new_status': 'cancelled',
      'source': 'schedule_reconciliation',
      'recorded_at': recordedAt,
    });
  }
}
