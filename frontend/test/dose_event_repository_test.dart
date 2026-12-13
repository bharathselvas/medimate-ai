import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:medimate_ai/core/database/app_database.dart';
import 'package:medimate_ai/features/home/data/dose_event_repository.dart';
import 'package:medimate_ai/features/home/data/dose_event_repository_exception.dart';
import 'package:medimate_ai/features/medications/data/medication_repository.dart';
import 'package:medimate_ai/features/medications/data/medication_management_models.dart';
import 'package:medimate_ai/features/medications/data/schedule_repository.dart';
import 'package:medimate_ai/features/profile/data/profile_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory directory;
  late String databasePath;
  late AppDatabase database;
  late MedicationRepository medications;
  late ScheduleRepository schedules;
  late DoseEventRepository events;
  late int medicationId;
  late DateTime clockNow;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    clockNow = DateTime.utc(2026, 1, 1);
    directory = await Directory.systemTemp.createTemp('medimate-dose-events-');
    databasePath = '${directory.path}/events.sqlite';
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    medications = MedicationRepository(Future.value(database));
    schedules = ScheduleRepository(
      Future.value(database),
      clock: () => clockNow,
    );
    events = DoseEventRepository(Future.value(database), clock: () => clockNow);
    medicationId = (await medications.create({
      'medicine_name': 'Dose test medicine',
    })).id;
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  Future<void> setTimezone(String timezone) async {
    await ProfileRepository(Future.value(database))
        .saveProfile(timezone: timezone);
  }

  Future<MedicationSchedule> createSchedule({
    String time = '08:30:00',
    String startDate = '2026-01-05',
    String? endDate,
    List<String> days = const ['monday'],
  }) => schedules.create(
    medicationId,
    _scheduleValues(
      time: time,
      startDate: startDate,
      endDate: endDate,
      days: days,
    ),
  );

  test(
    'generates selected weekdays within inclusive schedule boundaries',
    () async {
      await createSchedule(
        startDate: '2026-01-06',
        endDate: '2026-01-07',
        days: ['monday', 'tuesday', 'wednesday', 'thursday'],
      );
      expect(
        await events.generate(
          startDate: DateTime(2026, 1, 5),
          endDate: DateTime(2026, 1, 9),
        ),
        2,
      );
      final generated = await events.list(
        startDate: DateTime(2026, 1, 5),
        endDate: DateTime(2026, 1, 9),
      );
      expect(generated.map((event) => event.scheduledAt), [
        DateTime.utc(2026, 1, 6, 8, 30),
        DateTime.utc(2026, 1, 7, 8, 30),
      ]);
      expect(generated.map((event) => event.status), [
        'scheduled',
        'scheduled',
      ]);
      expect(generated.map((event) => event.medicationName), [
        'Dose test medicine',
        'Dose test medicine',
      ]);
      expect(generated.first.quantity, '1.25');
      expect(generated.first.timezone, 'UTC');
    },
  );

  test('ignores inactive schedules and non-active medications', () async {
    final schedule = await createSchedule();
    await schedules.setActive(schedule.id, false);
    await createSchedule();
    final paused = await medications.create({
      'medicine_name': 'Paused medicine',
      'status': 'paused',
    });
    final pausedSchedule = await schedules.create(paused.id, _scheduleValues());
    expect(
      await events.generate(
        startDate: DateTime(2026, 1, 5),
        endDate: DateTime(2026, 1, 5),
      ),
      1,
    );
    expect((await events.list()).single.medicationId, medicationId);
    expect((await schedules.get(pausedSchedule.id)).isActive, isTrue);
  });

  test(
    'medication start and end dates are inclusive dose-generation bounds',
    () async {
      final boundedMedication = await medications.create({
        'medicine_name': 'Date-bounded medicine',
        'start_date': '2026-01-06',
        'end_date': '2026-01-07',
      });
      await schedules.create(
        boundedMedication.id,
        _scheduleValues(
          startDate: '2026-01-05',
          endDate: '2026-01-09',
          days: ['monday', 'tuesday', 'wednesday', 'thursday', 'friday'],
        ),
      );

      await events.generate(
        startDate: DateTime(2026, 1, 5),
        endDate: DateTime(2026, 1, 9),
      );

      final boundedEvents = await events.list(
        medicationId: boundedMedication.id,
      );
      expect(boundedEvents.map((event) => event.scheduledAt), [
        DateTime.utc(2026, 1, 6, 8, 30),
        DateTime.utc(2026, 1, 7, 8, 30),
      ]);
    },
  );

  test('deactivating one schedule cancels only its future doses and preserves history', () async {
    final first = await createSchedule(
      startDate: '2026-01-05',
      endDate: '2026-01-07',
      days: ['monday', 'tuesday', 'wednesday'],
    );
    final second = await createSchedule(
      time: '10:00:00',
      startDate: '2026-01-05',
      endDate: '2026-01-07',
      days: ['monday', 'tuesday', 'wednesday'],
    );
    await events.generate(
      startDate: DateTime(2026, 1, 5),
      endDate: DateTime(2026, 1, 7),
    );
    await schedules.setActive(first.id, false);

    final scheduled = await events.list(status: 'scheduled');
    final cancelled = await events.list(status: 'cancelled');
    expect(scheduled, hasLength(3));
    expect(scheduled.every((event) => event.scheduleId == second.id), isTrue);
    expect(cancelled, hasLength(3));
    expect(cancelled.every((event) => event.scheduleId == first.id), isTrue);
    expect(
      (await events.statusHistory(cancelled.first.id))
          .map((change) => change.newStatus),
      ['scheduled', 'cancelled'],
    );
  });

  test('overdue status is unconfirmed, clock-based and reversible', () async {
    await createSchedule(startDate: '2026-01-05');
    await events.generate(
      startDate: DateTime.utc(2026, 1, 5),
      endDate: DateTime.utc(2026, 1, 5),
    );
    final eventId = (await events.list()).single.id;

    clockNow = DateTime.utc(2026, 1, 5, 8);
    expect((await events.get(eventId)).isOverdue, isFalse);
    clockNow = DateTime.utc(2026, 1, 5, 8, 30, 1);
    expect((await events.get(eventId)).isOverdue, isFalse);
    clockNow = DateTime.utc(2026, 1, 5, 10, 30);
    final atGraceBoundary = await events.get(eventId);
    expect(atGraceBoundary.isOverdue, isTrue);
    expect(atGraceBoundary.status, 'scheduled');

    await database.close();
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    events = DoseEventRepository(Future.value(database), clock: () => clockNow);
    final restored = await events.get(eventId);
    expect(restored.isOverdue, isTrue);
    expect(restored.status, 'scheduled');

    final taken = await events.updateStatus(eventId, 'taken');
    expect(taken.status, 'taken');
    expect(taken.actualTakenAt, clockNow);
    final skipped = await events.updateStatus(eventId, 'skipped');
    expect(skipped.status, 'skipped');
    expect(skipped.actualTakenAt, isNull);
    expect(
      (await events.statusHistory(eventId)).map((change) => change.newStatus),
      ['scheduled', 'taken', 'skipped'],
    );
  });

  test(
    'generation is idempotent and uniqueness is per schedule instant',
    () async {
      await createSchedule();
      expect(
        await events.generate(
          startDate: DateTime(2026, 1, 5),
          endDate: DateTime(2026, 1, 5),
        ),
        1,
      );
      expect(
        await events.generate(
          startDate: DateTime(2026, 1, 5),
          endDate: DateTime(2026, 1, 5),
        ),
        0,
      );
      expect(await events.list(), hasLength(1));
    },
  );

  test('uses the profile IANA timezone and stores UTC instants', () async {
    await setTimezone('Asia/Kolkata');
    await createSchedule(time: '08:30:00');
    expect(
      await events.generate(
        startDate: DateTime(2026, 1, 5),
        endDate: DateTime(2026, 1, 5),
      ),
      1,
    );
    final event = (await events.list(onDate: DateTime(2026, 1, 5))).single;
    expect(event.scheduledAt, DateTime.utc(2026, 1, 5, 3));
    expect(event.scheduledTime, '08:30:00');
    expect(event.timezone, 'Asia/Kolkata');
  });

  test(
    'skips one nonexistent DST occurrence while preserving other schedules',
    () async {
      await setTimezone('America/Los_Angeles');
      await createSchedule(
        time: '02:30:00',
        startDate: '2026-03-06',
        endDate: '2026-03-08',
        days: ['friday', 'sunday'],
      );
      await createSchedule(
        time: '09:00:00',
        startDate: '2026-03-08',
        endDate: '2026-03-08',
        days: ['sunday'],
      );

      final result = await events.generateWithConflicts(
        startDate: DateTime(2026, 3, 6),
        endDate: DateTime(2026, 3, 8),
      );

      expect(result.createdCount, 2);
      expect(result.conflicts, hasLength(1));
      expect(result.conflicts.single.localDate, DateTime.utc(2026, 3, 8));
      expect(result.conflicts.single.timezone, 'America/Los_Angeles');
      expect((await events.list()).map((event) => event.scheduledTime), [
        '02:30:00',
        '09:00:00',
      ]);
    },
  );

  test('ambiguous DST times use the first fold like the backend', () async {
    await setTimezone('America/Los_Angeles');
    await createSchedule(
      time: '01:30:00',
      startDate: '2026-11-01',
      days: ['sunday'],
    );
    expect(
      await events.generate(
        startDate: DateTime(2026, 11, 1),
        endDate: DateTime(2026, 11, 1),
      ),
      1,
    );
    expect(
      (await events.list()).single.scheduledAt,
      DateTime.utc(2026, 11, 1, 8, 30),
    );
  });

  test(
    'date range and status filters use profile-local calendar dates',
    () async {
      await setTimezone('Asia/Kolkata');
      await createSchedule(
        startDate: '2026-01-05',
        endDate: '2026-01-07',
        days: ['monday', 'tuesday', 'wednesday'],
      );
      await events.generate(
        startDate: DateTime(2026, 1, 5),
        endDate: DateTime(2026, 1, 7),
      );
      final middle = await events.list(
        startDate: DateTime(2026, 1, 6),
        endDate: DateTime(2026, 1, 6),
        status: 'scheduled',
        medicationId: medicationId,
      );
      expect(middle, hasLength(1));
      expect(middle.single.scheduledAt, DateTime.utc(2026, 1, 6, 3));
      expect(
        await events.list(
          startDate: DateTime(2026, 1, 6),
          endDate: DateTime(2026, 1, 6),
          status: 'taken',
        ),
        isEmpty,
      );
    },
  );

  test('rejects invalid and overlong generation ranges', () async {
    await expectLater(
      events.generate(
        startDate: DateTime(2026, 1, 2),
        endDate: DateTime(2026, 1, 1),
      ),
      throwsA(isA<DoseEventRepositoryException>()),
    );
    await expectLater(
      events.generate(
        startDate: DateTime(2026, 1, 1),
        endDate: DateTime(2027, 1, 2),
      ),
      throwsA(
        isA<DoseEventRepositoryException>().having(
          (error) => error.code,
          'code',
          DoseEventRepositoryError.rangeTooLarge,
        ),
      ),
    );
  });

  test('dose events persist after closing and reopening database', () async {
    await createSchedule();
    await events.generate(
      startDate: DateTime(2026, 1, 5),
      endDate: DateTime(2026, 1, 5),
    );
    await database.close();
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    events = DoseEventRepository(
      Future.value(database),
      clock: () => DateTime.utc(2026, 1, 1),
    );
    final saved = (await events.list()).single;
    expect(saved.scheduledAt, DateTime.utc(2026, 1, 5, 8, 30));
    expect(saved.medicationId, medicationId);
  });

  test(
    'version 11 migration preserves dose events and seeds status history',
    () async {
      final oldPath = '${directory.path}/version-ten.sqlite';
      final legacy = await databaseFactoryFfi.openDatabase(
        oldPath,
        options: OpenDatabaseOptions(
          version: 10,
          onCreate: (db, version) async {
            await db.execute('''
            CREATE TABLE dose_events (
              id INTEGER PRIMARY KEY,
              schedule_id INTEGER NOT NULL,
              medication_id INTEGER NOT NULL,
              scheduled_at TEXT NOT NULL,
              status TEXT NOT NULL,
              actual_taken_at TEXT,
              notes TEXT,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL
            )
          ''');
            await db.insert('dose_events', {
              'id': 42,
              'schedule_id': 3,
              'medication_id': 2,
              'scheduled_at': '2026-01-05T08:30:00.000Z',
              'status': 'taken',
              'actual_taken_at': '2026-01-05T08:35:00.000Z',
              'created_at': '2026-01-05T08:30:00.000Z',
              'updated_at': '2026-01-05T08:35:00.000Z',
            });
          },
        ),
      );
      await legacy.close();

      final upgraded = await AppDatabase.open(
        factory: databaseFactoryFfi,
        databasePath: oldPath,
      );
      final db = await upgraded.database;
      expect(await db.getVersion(), appDatabaseVersion);
      expect((await db.query('dose_events')).single['id'], 42);
      final audit = await db.query(
        'dose_event_status_history',
        where: 'dose_event_id = ?',
        whereArgs: [42],
      );
      expect(audit.single['new_status'], 'taken');
      expect(audit.single['source'], 'migration');
      await upgraded.close();
    },
  );
}

Map<String, dynamic> _scheduleValues({
  String time = '08:30:00',
  String startDate = '2026-01-05',
  String? endDate,
  List<String> days = const ['monday'],
}) => {
  'scheduled_time': time,
  'dose_quantity': '1.25',
  'dose_unit': 'tablet',
  'recurrence_days': days,
  'start_date': startDate,
  'end_date': endDate,
};
