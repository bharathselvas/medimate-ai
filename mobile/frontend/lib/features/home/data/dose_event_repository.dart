import 'package:sqflite/sqflite.dart';
import 'package:timezone/timezone.dart' as timezone;

import '../../../core/database/app_database.dart';
import '../../medications/data/schedule_recurrence_service.dart';
import '../../medications/data/schedule_repository_exception.dart';
import '../../medications/data/stock_repository.dart';
import '../../medications/data/stock_repository_exception.dart';
import '../../profile/data/profile_repository.dart';
import '../../reminders/data/profile_time.dart' as profile_time;
import 'dose_event.dart';
import 'dose_event_repository_exception.dart';

const doseEventStatuses = {'scheduled', 'taken', 'skipped', 'missed'};
const doseEventListStatuses = {...doseEventStatuses, 'cancelled'};
const doseOverdueGracePeriod = Duration(hours: 2);

class DoseScheduleConflict {
  const DoseScheduleConflict({
    required this.scheduleId,
    required this.localDate,
    required this.scheduledTime,
    required this.timezone,
    required this.message,
  });

  final int scheduleId;
  final DateTime localDate;
  final String scheduledTime;
  final String timezone;
  final String message;
}

class DoseGenerationResult {
  const DoseGenerationResult({
    required this.createdCount,
    required this.conflicts,
  });

  final int createdCount;
  final List<DoseScheduleConflict> conflicts;
}

class DoseEventStatusChange {
  const DoseEventStatusChange({
    required this.id,
    required this.newStatus,
    required this.source,
    required this.recordedAt,
    this.previousStatus,
  });

  final int id;
  final String? previousStatus;
  final String newStatus;
  final String source;
  final DateTime recordedAt;
}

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
  }) async => (await generateWithConflicts(
    startDate: startDate,
    endDate: endDate,
  )).createdCount;

  Future<DoseGenerationResult> generateWithConflicts({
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
    final nowValue = _clock().toUtc();
    final now = _timestamp(nowValue);
    return database.transaction((transaction) async {
      final conflicts = <DoseScheduleConflict>[];
      await _reconcileFutureEvents(
        transaction,
        timezoneName: timezoneName,
        now: nowValue,
        recordedAt: now,
      );
      final schedules = await transaction.rawQuery(
        '''
        SELECT s.*, m.start_date AS medication_start_date,
               m.end_date AS medication_end_date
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
        final medicationStart = schedule['medication_start_date'] == null
            ? null
            : DateTime.parse(schedule['medication_start_date']! as String);
        final medicationEnd = schedule['medication_end_date'] == null
            ? null
            : DateTime.parse(schedule['medication_end_date']! as String);
        final daysOfWeek = schedule['days_of_week']! as int;
        final scheduledTime = schedule['scheduled_time']! as String;
        for (final date in recurrence.occurrenceDates(
          startDate: first,
          endDate: last,
          scheduleStart: scheduleStart,
          scheduleEnd: scheduleEnd,
          daysOfWeek: daysOfWeek,
        )) {
          if (!_medicationDateApplies(date, medicationStart, medicationEnd)) {
            continue;
          }
          final DateTime scheduledAt;
          try {
            scheduledAt = recurrence.localWallTimeToUtc(
              date,
              scheduledTime,
              timezoneName,
            );
          } on ScheduleRepositoryException catch (error) {
            if (error.code != ScheduleRepositoryError.nonexistentLocalTime) {
              rethrow;
            }
            conflicts.add(
              DoseScheduleConflict(
                scheduleId: schedule['id']! as int,
                localDate: date,
                scheduledTime: scheduledTime,
                timezone: timezoneName,
                message: error.message,
              ),
            );
            continue;
          }
          final scheduledAtText = _timestamp(scheduledAt);
          final existing = await transaction.query(
            'dose_events',
            where: 'schedule_id = ? AND scheduled_at = ?',
            whereArgs: [schedule['id'], scheduledAtText],
            limit: 1,
          );
          if (existing.isNotEmpty) {
            final row = existing.single;
            if (row['status'] == 'scheduled' && row['cancelled_at'] != null) {
              await transaction.update(
                'dose_events',
                {
                  'cancelled_at': null,
                  'inventory_issue_code': null,
                  'updated_at': now,
                },
                where: 'id = ?',
                whereArgs: [row['id']],
              );
              await _recordStatusChange(
                transaction,
                eventId: row['id']! as int,
                previousStatus: 'cancelled',
                newStatus: 'scheduled',
                source: 'generation',
                recordedAt: now,
              );
            }
            continue;
          }
          final id = await transaction.insert('dose_events', {
            'schedule_id': schedule['id'],
            'medication_id': schedule['medication_id'],
            'scheduled_at': scheduledAtText,
            'status': 'scheduled',
            'created_at': now,
            'updated_at': now,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
          if (id != 0) {
            created++;
            await _recordStatusChange(
              transaction,
              eventId: id,
              previousStatus: null,
              newStatus: 'scheduled',
              source: 'generation',
              recordedAt: now,
            );
          }
        }
      }
      return DoseGenerationResult(
        createdCount: created,
        conflicts: List.unmodifiable(conflicts),
      );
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
    await generate(startDate: day, endDate: day);
    return list(startDate: day, endDate: day);
  }

  Future<List<DoseEventStatusChange>> statusHistory(int eventId) async {
    final database = await _database;
    final rows = await (await database.database).query(
      'dose_event_status_history',
      where: 'dose_event_id = ?',
      whereArgs: [eventId],
      orderBy: 'id',
    );
    return rows
        .map(
          (row) => DoseEventStatusChange(
            id: row['id']! as int,
            previousStatus: row['previous_status'] as String?,
            newStatus: row['new_status']! as String,
            source: row['source']! as String,
            recordedAt: DateTime.parse(row['recorded_at']! as String).toUtc(),
          ),
        )
        .toList();
  }

  Future<DoseEvent> get(int eventId) async {
    final timezoneName = await ProfileRepository(_database).timezone();
    final database = await _database;
    final rows = await (await database.database).rawQuery(
      _eventSelect('e.id = ?'),
      [eventId],
    );
    if (rows.isEmpty) _notFound();
    return _fromRow(rows.single, timezoneName, now: _clock().toUtc());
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
    final database = await _database;
    final now = _timestamp(nowValue);
    await database.transaction((transaction) async {
      final rows = await transaction.rawQuery(_eventSelect('e.id = ?'), [
        eventId,
      ]);
      if (rows.isEmpty) _notFound();
      final current = rows.single;
      final currentStatus = current['status']! as String;
      if (currentStatus == 'cancelled') {
        throw const DoseEventRepositoryException(
          DoseEventRepositoryError.eventCancelled,
          'This dose was cancelled because its schedule changed.',
        );
      }

      final takenAt = status != 'taken'
          ? null
          : actualTakenAt != null
          ? _timestamp(actualTakenAt)
          : currentStatus == 'taken'
          ? current['actual_taken_at'] as String?
          : now;
      final previousTakenAt = current['actual_taken_at'] as String?;
      if (status != currentStatus || takenAt != previousTakenAt) {
        await transaction.update(
          'dose_events',
          {
            'status': status,
            'actual_taken_at': takenAt,
            'inventory_issue_code': null,
            'updated_at': now,
          },
          where: 'id = ?',
          whereArgs: [eventId],
        );
        if (status != currentStatus) {
          await _recordStatusChange(
            transaction,
            eventId: eventId,
            previousStatus: currentStatus,
            newStatus: status,
            source: 'user',
            recordedAt: now,
          );
        }
      }
    });
    final inventoryIssue = await _synchronizeInventory(
      eventId,
      recordedAt: now,
    );
    final updated = await get(eventId);
    if (inventoryIssue != null &&
        updated.inventoryIssueCode != inventoryIssue) {
      return updated.copyWith(inventoryIssueCode: inventoryIssue);
    }
    return updated;
  }

  Future<String?> _synchronizeInventory(
    int eventId, {
    required String recordedAt,
  }) async {
    final database = await _database;
    String? issueCode;
    try {
      await database.transaction((transaction) async {
        final rows = await transaction.rawQuery(
          '''
          SELECT e.status, e.cancelled_at, e.medication_id,
                 s.dose_quantity_milliunits, s.dose_unit
          FROM dose_events AS e
          JOIN schedules AS s
            ON s.id = e.schedule_id AND s.medication_id = e.medication_id
          WHERE e.id = ?
          ''',
          [eventId],
        );
        if (rows.isEmpty) _notFound();
        final event = rows.single;
        if (event['status'] == 'taken' && event['cancelled_at'] == null) {
          await stockRepository.applyTakenDose(
            transaction,
            medicationId: event['medication_id']! as int,
            doseEventId: eventId,
            doseQuantityMilliunits: event['dose_quantity_milliunits']! as int,
            doseUnit: event['dose_unit']! as String,
            createdAt: recordedAt,
          );
        } else {
          await stockRepository.reverseTakenDose(
            transaction,
            medicationId: event['medication_id']! as int,
            doseEventId: eventId,
            createdAt: recordedAt,
          );
        }
      });
    } on StockRepositoryException catch (error) {
      issueCode = error.code.name;
    } on DatabaseException {
      issueCode = 'inventory_update_failed';
    }
    try {
      await (await database.database).update(
        'dose_events',
        {'inventory_issue_code': issueCode, 'updated_at': recordedAt},
        where: 'id = ?',
        whereArgs: [eventId],
      );
    } on DatabaseException {
      issueCode ??= 'inventory_update_failed';
    }
    return issueCode;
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
    if (status != null && !doseEventListStatuses.contains(status)) {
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
    if (status == 'cancelled') {
      conditions.add('e.cancelled_at IS NOT NULL');
    } else if (status != null) {
      conditions.add('e.status = ?');
      arguments.add(status);
      conditions.add('e.cancelled_at IS NULL');
    } else {
      conditions.add('e.cancelled_at IS NULL');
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
    return rows
        .map((row) => _fromRow(row, timezoneName, now: _clock().toUtc()))
        .toList();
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

  Future<DoseGenerationResult> generateUpcoming({int horizonDays = 30}) async {
    if (horizonDays < 1 || horizonDays > maxDoseGenerationDays) {
      throw const DoseEventRepositoryException(
        DoseEventRepositoryError.rangeTooLarge,
        'The upcoming dose generation horizon must be between 1 and 366 days.',
      );
    }
    final timezoneName = await ProfileRepository(_database).timezone();
    final today = profile_time.currentDateInTimezone(
      timezoneName,
      now: _clock().toUtc(),
    );
    return generateWithConflicts(
      startDate: today,
      endDate: today.add(Duration(days: horizonDays - 1)),
    );
  }

  Future<void> _reconcileFutureEvents(
    Transaction transaction, {
    required String timezoneName,
    required DateTime now,
    required String recordedAt,
  }) async {
    final rows = await transaction.rawQuery(
      '''
      SELECT e.id, e.schedule_id, e.medication_id, e.scheduled_at,
             s.is_active, s.scheduled_time, s.days_of_week,
             s.start_date AS schedule_start_date,
             s.end_date AS schedule_end_date,
             m.status AS medication_status,
             m.start_date AS medication_start_date,
             m.end_date AS medication_end_date
      FROM dose_events AS e
      JOIN schedules AS s
        ON s.id = e.schedule_id AND s.medication_id = e.medication_id
      JOIN medications AS m ON m.id = e.medication_id
      WHERE e.status = 'scheduled'
        AND e.cancelled_at IS NULL
        AND e.scheduled_at > ?
      ORDER BY e.scheduled_at, e.id
      ''',
      [_timestamp(now)],
    );
    final location = profile_time.timezoneLocation(timezoneName);
    for (final row in rows) {
      final scheduledAt = DateTime.parse(row['scheduled_at']! as String)
          .toUtc();
      final local = timezone.TZDateTime.from(scheduledAt, location);
      final localDate = DateTime.utc(local.year, local.month, local.day);
      final scheduleStart = DateTime.parse(
        row['schedule_start_date']! as String,
      );
      final scheduleEnd = row['schedule_end_date'] == null
          ? null
          : DateTime.parse(row['schedule_end_date']! as String);
      final medicationStart = row['medication_start_date'] == null
          ? null
          : DateTime.parse(row['medication_start_date']! as String);
      final medicationEnd = row['medication_end_date'] == null
          ? null
          : DateTime.parse(row['medication_end_date']! as String);
      final scheduleStartText = _dateText(scheduleStart);
      final scheduleEndText = scheduleEnd == null
          ? null
          : _dateText(scheduleEnd);
      final dateText = _dateText(localDate);
      final daysOfWeek = row['days_of_week']! as int;
      var isCurrent =
          row['is_active'] == 1 &&
          row['medication_status'] == 'active' &&
          dateText.compareTo(scheduleStartText) >= 0 &&
          (scheduleEndText == null ||
              dateText.compareTo(scheduleEndText) <= 0) &&
          _medicationDateApplies(localDate, medicationStart, medicationEnd) &&
          daysOfWeek & (1 << (localDate.weekday - 1)) != 0;
      if (isCurrent) {
        try {
          isCurrent =
              recurrence
                  .localWallTimeToUtc(
                    localDate,
                    row['scheduled_time']! as String,
                    timezoneName,
                  )
                  .toUtc() ==
              scheduledAt;
        } on ScheduleRepositoryException catch (error) {
          if (error.code != ScheduleRepositoryError.nonexistentLocalTime) {
            rethrow;
          }
          isCurrent = false;
        }
      }
      if (isCurrent) continue;
      final eventId = row['id']! as int;
      await transaction.update(
        'dose_events',
        {'cancelled_at': recordedAt, 'updated_at': recordedAt},
        where: 'id = ? AND cancelled_at IS NULL',
        whereArgs: [eventId],
      );
      await _recordStatusChange(
        transaction,
        eventId: eventId,
        previousStatus: 'scheduled',
        newStatus: 'cancelled',
        source: 'schedule_reconciliation',
        recordedAt: recordedAt,
      );
    }
  }

  static Future<void> _recordStatusChange(
    Transaction transaction, {
    required int eventId,
    required String? previousStatus,
    required String newStatus,
    required String source,
    required String recordedAt,
  }) async {
    await transaction.insert('dose_event_status_history', {
      'dose_event_id': eventId,
      'previous_status': previousStatus,
      'new_status': newStatus,
      'source': source,
      'recorded_at': recordedAt,
    });
  }

  static bool _medicationDateApplies(
    DateTime date,
    DateTime? startDate,
    DateTime? endDate,
  ) {
    final dateText = _dateText(date);
    return (startDate == null ||
            dateText.compareTo(_dateText(startDate)) >= 0) &&
        (endDate == null || dateText.compareTo(_dateText(endDate)) <= 0);
  }

  static String _eventSelect(String? where, {bool orderBy = false}) =>
      '''
    SELECT
      e.id, e.schedule_id, e.medication_id, e.scheduled_at,
      CASE WHEN e.cancelled_at IS NULL THEN e.status ELSE 'cancelled' END AS status,
      e.actual_taken_at, e.notes, e.created_at, e.updated_at,
      e.cancelled_at, e.inventory_issue_code,
      m.medicine_name, s.scheduled_time, s.dose_quantity_milliunits,
      s.dose_unit
    FROM dose_events AS e
    JOIN schedules AS s
      ON s.id = e.schedule_id AND s.medication_id = e.medication_id
    JOIN medications AS m ON m.id = e.medication_id
    ${where == null ? '' : 'WHERE $where'}
    ${orderBy ? 'ORDER BY e.scheduled_at, e.id' : ''}
  ''';

  static DoseEvent _fromRow(
    Map<String, Object?> row,
    String timezoneName, {
    required DateTime now,
  }) {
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
      cancelledAt: _dateTime(row['cancelled_at'] as String?),
      inventoryIssueCode: row['inventory_issue_code'] as String?,
      isOverdue:
          row['status'] == 'scheduled' &&
          !scheduledAt.add(doseOverdueGracePeriod).isAfter(now.toUtc()),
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
