import 'package:sqflite/sqflite.dart';
import 'package:timezone/timezone.dart' as timezone;

import '../../../core/database/app_database.dart';
import '../../medications/data/schedule_recurrence_service.dart';
import '../../medications/data/schedule_repository_exception.dart';
import '../../medications/data/stock_repository.dart';
import '../../profile/data/profile_repository.dart';
import '../../reminders/data/profile_time.dart' as profile_time;
import 'dose_event.dart';
import 'dose_event_repository_exception.dart';

const doseEventStatuses = {'scheduled', 'taken', 'skipped', 'missed'};

class DoseEventRepository {
  DoseEventRepository(
    this._database, {
    this.recurrence = const ScheduleRecurrenceService(),
    StockRepository? stockRepository,
    DateTime Function()? clock,
  }) : stockRepository = stockRepository ?? StockRepository(_database),
       _clock = clock ?? DateTime.now;

  final Future<AppDatabase> _database;
  final ScheduleRecurrenceService recurrence;
  final StockRepository stockRepository;
  final DateTime Function() _clock;

  Future<int> generate({
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    final first = _dateOnly(startDate);
    final last = _dateOnly(endDate);
    if (last.isBefore(first)) {
      _invalidRange('End date cannot be earlier than start date.');
    }
    if (last.difference(first).inDays + 1 > maxDoseGenerationDays) {
      throw const DoseEventRepositoryException(
        DoseEventRepositoryError.rangeTooLarge,
        'Dose generation range cannot exceed 366 days.',
      );
    }
    final database = await _database;
    final timezoneName = await ProfileRepository(_database).timezone();
    try {
      profile_time.timezoneLocation(timezoneName);
    } on Exception {
      throw const ScheduleRepositoryException(
        ScheduleRepositoryError.invalidTimezone,
        'The profile timezone is invalid. Update it in Profile settings.',
      );
    }
    final now = _timestamp(_clock());
    return database.transaction((transaction) async {
      final schedules = await transaction.rawQuery(
        '''
        SELECT s.*
        FROM schedules AS s
        JOIN medications AS m ON m.id = s.medication_id
        WHERE s.is_active = 1
          AND m.status = 'active'
          AND s.start_date <= ?
          AND (s.end_date IS NULL OR s.end_date >= ?)
        ORDER BY s.id
        ''',
        [_dateText(last), _dateText(first)],
      );
      var created = 0;
      for (final schedule in schedules) {
        final scheduleStart = DateTime.parse(schedule['start_date']! as String);
        final scheduleEnd = schedule['end_date'] == null
            ? null
            : DateTime.parse(schedule['end_date']! as String);
        final daysOfWeek = schedule['days_of_week']! as int;
        final scheduledTime = schedule['scheduled_time']! as String;
        for (final date in recurrence.occurrenceDates(
          startDate: first,
          endDate: last,
          scheduleStart: scheduleStart,
          scheduleEnd: scheduleEnd,
          daysOfWeek: daysOfWeek,
        )) {
          final scheduledAt = recurrence.localWallTimeToUtc(
            date,
            scheduledTime,
            timezoneName,
          );
          final id = await transaction.insert('dose_events', {
            'schedule_id': schedule['id'],
            'medication_id': schedule['medication_id'],
            'scheduled_at': _timestamp(scheduledAt),
            'status': 'scheduled',
            'created_at': now,
            'updated_at': now,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
          if (id != 0) created++;
        }
      }
      return created;
    });
  }

  Future<List<DoseEvent>> today() async {
    final timezoneName = await ProfileRepository(_database).timezone();
    final DateTime day;
    try {
      day = profile_time.currentDateInTimezone(
        timezoneName,
        now: _clock().toUtc(),
      );
    } on Exception {
      throw const ScheduleRepositoryException(
        ScheduleRepositoryError.invalidTimezone,
        'The profile timezone is invalid. Update it in Profile settings.',
      );
    }
    return list(startDate: day, endDate: day);
  }

  Future<DoseEvent> get(int eventId) async {
    final timezoneName = await ProfileRepository(_database).timezone();
    final database = await _database;
    final rows = await (await database.database).rawQuery(
      _eventSelect('e.id = ?'),
      [eventId],
    );
    if (rows.isEmpty) _notFound();
    return _fromRow(rows.single, timezoneName);
  }

  Future<DoseEvent> updateStatus(
    int eventId,
    String status, {
    DateTime? actualTakenAt,
  }) async {
    if (!doseEventStatuses.contains(status)) {
      throw const DoseEventRepositoryException(
        DoseEventRepositoryError.unsupportedStatus,
        'Choose a supported dose status.',
      );
    }
    if (status != 'taken' && actualTakenAt != null) {
      throw const DoseEventRepositoryException(
        DoseEventRepositoryError.invalidActualTakenAt,
        'Actual taken time is only valid for taken doses.',
      );
    }
    final nowValue = _clock().toUtc();
    if (actualTakenAt != null && actualTakenAt.toUtc().isAfter(nowValue)) {
      throw const DoseEventRepositoryException(
        DoseEventRepositoryError.invalidActualTakenAt,
        'Actual taken time cannot be in the future.',
      );
    }
    final timezoneName = await ProfileRepository(_database).timezone();
    final database = await _database;
    final now = _timestamp(nowValue);
    return database.transaction((transaction) async {
      final rows = await transaction.rawQuery(_eventSelect('e.id = ?'), [
        eventId,
      ]);
      if (rows.isEmpty) _notFound();
      final current = rows.single;
      final currentStatus = current['status']! as String;
      if (status == 'taken' && currentStatus != 'taken') {
        await stockRepository.applyTakenDose(
          transaction,
          medicationId: current['medication_id']! as int,
          doseEventId: eventId,
          doseQuantityMilliunits: current['dose_quantity_milliunits']! as int,
          doseUnit: current['dose_unit']! as String,
          createdAt: now,
        );
      } else if (currentStatus == 'taken' && status != 'taken') {
        await stockRepository.reverseTakenDose(
          transaction,
          medicationId: current['medication_id']! as int,
          doseEventId: eventId,
          createdAt: now,
        );
      }

      final takenAt = status != 'taken'
          ? null
          : actualTakenAt != null
          ? _timestamp(actualTakenAt)
          : currentStatus == 'taken'
          ? current['actual_taken_at'] as String?
          : now;
      await transaction.update(
        'dose_events',
        {'status': status, 'actual_taken_at': takenAt, 'updated_at': now},
        where: 'id = ?',
        whereArgs: [eventId],
      );
      final updated = await transaction.rawQuery(_eventSelect('e.id = ?'), [
        eventId,
      ]);
      return _fromRow(updated.single, timezoneName);
    });
  }

  Future<List<DoseEvent>> list({
    DateTime? onDate,
    DateTime? startDate,
    DateTime? endDate,
    String? status,
    int? medicationId,
  }) async {
    if (onDate != null && (startDate != null || endDate != null)) {
      _invalidRange('Use either a single date or a date range.');
    }
    if (startDate != null &&
        endDate != null &&
        _dateOnly(endDate).isBefore(_dateOnly(startDate))) {
      _invalidRange('End date cannot be earlier than start date.');
    }
    if (status != null && !doseEventStatuses.contains(status)) {
      throw const DoseEventRepositoryException(
        DoseEventRepositoryError.unsupportedStatus,
        'Choose a supported dose status.',
      );
    }
    final timezoneName = await ProfileRepository(_database).timezone();
    final conditions = <String>[];
    final arguments = <Object?>[];
    final rangeStart = onDate ?? startDate;
    final rangeEnd = onDate ?? endDate;
    if (rangeStart != null) {
      final (start, _) = recurrence.localDateRangeToUtc(
        rangeStart,
        rangeStart,
        timezoneName,
      );
      conditions.add('e.scheduled_at >= ?');
      arguments.add(_timestamp(start));
    }
    if (rangeEnd != null) {
      final (_, end) = recurrence.localDateRangeToUtc(
        rangeEnd,
        rangeEnd,
        timezoneName,
      );
      conditions.add('e.scheduled_at < ?');
      arguments.add(_timestamp(end));
    }
    if (status != null) {
      conditions.add('e.status = ?');
      arguments.add(status);
    }
    if (medicationId != null) {
      conditions.add('e.medication_id = ?');
      arguments.add(medicationId);
    }
    final where = conditions.isEmpty ? null : conditions.join(' AND ');
    final database = await _database;
    final rows = await (await database.database).rawQuery(
      _eventSelect(where, orderBy: true),
      arguments,
    );
    return rows.map((row) => _fromRow(row, timezoneName)).toList();
  }

  Future<List<DoseEvent>> history({
    required int medicationId,
    DateTime? startDate,
    DateTime? endDate,
    String? status,
  }) => list(
    medicationId: medicationId,
    startDate: startDate,
    endDate: endDate,
    status: status,
  );

  static String _eventSelect(String? where, {bool orderBy = false}) =>
      '''
    SELECT
      e.id, e.schedule_id, e.medication_id, e.scheduled_at, e.status,
      e.actual_taken_at, e.notes, e.created_at, e.updated_at,
      m.medicine_name, s.scheduled_time, s.dose_quantity_milliunits,
      s.dose_unit
    FROM dose_events AS e
    JOIN schedules AS s
      ON s.id = e.schedule_id AND s.medication_id = e.medication_id
    JOIN medications AS m ON m.id = e.medication_id
    ${where == null ? '' : 'WHERE $where'}
    ${orderBy ? 'ORDER BY e.scheduled_at, e.id' : ''}
  ''';

  static DoseEvent _fromRow(Map<String, Object?> row, String timezoneName) {
    final scheduledAt = DateTime.parse(row['scheduled_at']! as String).toUtc();
    final local = timezone.TZDateTime.from(
      scheduledAt,
      profile_time.timezoneLocation(timezoneName),
    );
    return DoseEvent(
      id: row['id']! as int,
      scheduleId: row['schedule_id']! as int,
      medicationId: row['medication_id']! as int,
      medicationName: row['medicine_name']! as String,
      scheduledAt: scheduledAt,
      scheduledTime: _timeText(local.hour, local.minute, local.second),
      timezone: timezoneName,
      quantity: _quantityText(row['dose_quantity_milliunits']! as int),
      unit: row['dose_unit']! as String,
      status: row['status']! as String,
      actualTakenAt: _dateTime(row['actual_taken_at'] as String?),
      notes: row['notes'] as String?,
      createdAt: _dateTime(row['created_at'] as String?),
      updatedAt: _dateTime(row['updated_at'] as String?),
    );
  }

  static DateTime _dateOnly(DateTime value) =>
      DateTime.utc(value.year, value.month, value.day);

  static String _dateText(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  static String _timeText(int hour, int minute, int second) =>
      '${hour.toString().padLeft(2, '0')}:'
      '${minute.toString().padLeft(2, '0')}:'
      '${second.toString().padLeft(2, '0')}';

  static String _quantityText(int milliunits) {
    final whole = milliunits ~/ 1000;
    final fraction = (milliunits % 1000).toString().padLeft(3, '0');
    final normalizedFraction = fraction.replaceFirst(RegExp(r'0+$'), '');
    return normalizedFraction.isEmpty ? '$whole' : '$whole.$normalizedFraction';
  }

  static String _timestamp(DateTime value) => value.toUtc().toIso8601String();

  static DateTime? _dateTime(String? value) =>
      value == null ? null : DateTime.parse(value);

  static Never _invalidRange(String message) =>
      throw DoseEventRepositoryException(
        DoseEventRepositoryError.invalidRange,
        message,
      );

  static Never _notFound() => throw const DoseEventRepositoryException(
    DoseEventRepositoryError.eventNotFound,
    'Dose event not found.',
  );
}
