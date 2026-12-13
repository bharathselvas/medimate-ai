import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import '../../home/data/dose_event_cancellation.dart';
import 'medication_management_models.dart';
import 'schedule_recurrence_service.dart';
import 'schedule_repository_exception.dart';

class ScheduleRepository {
  ScheduleRepository(
    this._database, {
    this.recurrence = const ScheduleRecurrenceService(),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Future<AppDatabase> _database;
  final ScheduleRecurrenceService recurrence;
  final DateTime Function() _clock;

  Future<List<MedicationSchedule>> list() async {
    final database = await _database;
    final rows = await (await database.database).query(
      'schedules',
      orderBy: 'id',
    );
    return rows.map(_fromRow).toList();
  }

  Future<List<MedicationSchedule>> forMedication(int medicationId) async {
    final database = await _database;
    final db = await database.database;
    final medicine = await db.query(
      'medications',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [medicationId],
      limit: 1,
    );
    if (medicine.isEmpty) _medicationNotFound();
    final rows = await db.query(
      'schedules',
      where: 'medication_id = ?',
      whereArgs: [medicationId],
      orderBy: 'id',
    );
    return rows.map(_fromRow).toList();
  }

  Future<MedicationSchedule> get(int scheduleId) async {
    final database = await _database;
    final rows = await (await database.database).query(
      'schedules',
      where: 'id = ?',
      whereArgs: [scheduleId],
      limit: 1,
    );
    if (rows.isEmpty) _scheduleNotFound();
    return _fromRow(rows.single);
  }

  Future<MedicationSchedule> create(
    int medicationId,
    Map<String, dynamic> values,
  ) async {
    final database = await _database;
    final id = await database.transaction(
      (transaction) => createInTransaction(transaction, medicationId, values),
    );
    return get(id);
  }

  Future<int> createInTransaction(
    Transaction transaction,
    int medicationId,
    Map<String, dynamic> values,
  ) async {
    final fields = recurrence.validateScheduleInput(
      values,
      includeActive: true,
    );
    final medication = await transaction.query(
      'medications',
      columns: ['status'],
      where: 'id = ?',
      whereArgs: [medicationId],
      limit: 1,
    );
    if (medication.isEmpty) _medicationNotFound();
    if (_scheduleRestrictedMedicationStatus(
      medication.single['status'] as String,
    )) {
      _cannotActivate();
    }
    final now = _timestamp();
    return transaction.insert('schedules', {
      'medication_id': medicationId,
      ..._toRow(fields),
      'is_active': fields.isActive == true ? 1 : 0,
      'created_at': now,
      'updated_at': now,
    });
  }

  Future<MedicationSchedule> update(
    int scheduleId,
    Map<String, dynamic> values,
  ) async {
    final fields = recurrence.validateScheduleInput(values);
    final database = await _database;
    final now = _timestamp();
    await database.transaction((transaction) async {
      final existing = await transaction.query(
        'schedules',
        where: 'id = ?',
        whereArgs: [scheduleId],
        limit: 1,
      );
      if (existing.isEmpty) _scheduleNotFound();
      await transaction.update(
        'schedules',
        {..._toRow(fields), 'updated_at': now},
        where: 'id = ?',
        whereArgs: [scheduleId],
      );
      await cancelFutureScheduledDoseEvents(
        transaction,
        scheduleId: scheduleId,
        recordedAt: now,
      );
    });
    return get(scheduleId);
  }

  Future<MedicationSchedule> setActive(int scheduleId, bool isActive) async {
    final database = await _database;
    final now = _timestamp();
    await database.transaction((transaction) async {
      final existing = await transaction.query(
        'schedules',
        columns: ['medication_id'],
        where: 'id = ?',
        whereArgs: [scheduleId],
        limit: 1,
      );
      if (existing.isEmpty) _scheduleNotFound();
      if (isActive) {
        final medication = await transaction.query(
          'medications',
          columns: ['status'],
          where: 'id = ?',
          whereArgs: [existing.single['medication_id']],
          limit: 1,
        );
        if (medication.isEmpty) _medicationNotFound();
        if (_scheduleRestrictedMedicationStatus(
          medication.single['status'] as String,
        )) {
          _cannotActivate();
        }
      }
      await transaction.update(
        'schedules',
        {'is_active': isActive ? 1 : 0, 'updated_at': now},
        where: 'id = ?',
        whereArgs: [scheduleId],
      );
      if (!isActive) {
        await cancelFutureScheduledDoseEvents(
          transaction,
          scheduleId: scheduleId,
          recordedAt: now,
        );
      }
    });
    return get(scheduleId);
  }

  Future<void> delete(int scheduleId) async {
    final database = await _database;
    final now = _timestamp();
    await database.transaction((transaction) async {
      final existing = await transaction.query(
        'schedules',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [scheduleId],
        limit: 1,
      );
      if (existing.isEmpty) _scheduleNotFound();
      final events = await transaction.query(
        'dose_events',
        columns: ['id'],
        where: 'schedule_id = ?',
        whereArgs: [scheduleId],
        limit: 1,
      );
      if (events.isNotEmpty) {
        await transaction.update(
          'schedules',
          {'is_active': 0, 'updated_at': now},
          where: 'id = ?',
          whereArgs: [scheduleId],
        );
        await cancelFutureScheduledDoseEvents(
          transaction,
          scheduleId: scheduleId,
          recordedAt: now,
        );
      } else {
        await transaction.delete(
          'schedules',
          where: 'id = ?',
          whereArgs: [scheduleId],
        );
      }
    });
  }

  static MedicationSchedule _fromRow(Map<String, Object?> row) {
    final mask = row['days_of_week']! as int;
    return MedicationSchedule(
      id: row['id']! as int,
      medicationId: row['medication_id']! as int,
      scheduledTime: row['scheduled_time']! as String,
      doseQuantity: _quantityText(row['dose_quantity_milliunits']! as int),
      doseUnit: row['dose_unit']! as String,
      recurrenceDays: [
        for (var index = 0; index < scheduleWeekdays.length; index++)
          if (mask & (1 << index) != 0) scheduleWeekdays[index],
      ],
      startDate: DateTime.parse(row['start_date']! as String),
      endDate: _date(row['end_date'] as String?),
      isActive: row['is_active'] == 1,
      createdAt: DateTime.parse(row['created_at']! as String),
      updatedAt: DateTime.parse(row['updated_at']! as String),
    );
  }

  static Map<String, Object?> _toRow(ValidatedScheduleFields fields) => {
    'scheduled_time': fields.scheduledTime,
    'dose_quantity_milliunits': fields.doseQuantityMilliunits,
    'dose_unit': fields.doseUnit,
    'days_of_week': fields.daysOfWeek,
    'start_date': fields.startDate,
    'end_date': fields.endDate,
  };

  static String _quantityText(int milliunits) {
    final whole = milliunits ~/ 1000;
    final fraction = (milliunits % 1000).toString().padLeft(3, '0');
    final normalizedFraction = fraction.replaceFirst(RegExp(r'0+$'), '');
    return normalizedFraction.isEmpty ? '$whole' : '$whole.$normalizedFraction';
  }

  static DateTime? _date(String? value) =>
      value == null ? null : DateTime.parse(value);

  String _timestamp() => _clock().toUtc().toIso8601String();

  static bool _scheduleRestrictedMedicationStatus(String status) =>
      status == 'completed' || status == 'discontinued';

  static Never _medicationNotFound() => throw const ScheduleRepositoryException(
    ScheduleRepositoryError.medicationNotFound,
    'Medication not found.',
  );

  static Never _scheduleNotFound() => throw const ScheduleRepositoryException(
    ScheduleRepositoryError.scheduleNotFound,
    'Schedule not found.',
  );

  static Never _cannotActivate() => throw const ScheduleRepositoryException(
    ScheduleRepositoryError.cannotActivate,
    'Schedules cannot be created or activated for completed or discontinued medications.',
  );
}
