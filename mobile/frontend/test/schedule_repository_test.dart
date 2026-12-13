import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:medimate_ai/core/database/app_database.dart';
import 'package:medimate_ai/features/medications/data/medication_repository.dart';
import 'package:medimate_ai/features/medications/data/schedule_repository.dart';
import 'package:medimate_ai/features/medications/data/schedule_repository_exception.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory directory;
  late String databasePath;
  late AppDatabase database;
  late MedicationRepository medications;
  late ScheduleRepository schedules;
  late int medicationId;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('medimate-schedules-');
    databasePath = '${directory.path}/schedules.sqlite';
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    medications = MedicationRepository(Future.value(database));
    schedules = ScheduleRepository(Future.value(database));
    medicationId = (await medications.create(_medication())).id;
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  test(
    'schema version 6 retains schedule and dose-event constraints',
    () async {
      final db = await database.database;
      expect(await db.getVersion(), appDatabaseVersion);
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN ('schedules', 'dose_events') ORDER BY name",
      );
      expect(tables.map((row) => row['name']), ['dose_events', 'schedules']);
      final indexes = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'ix_%' AND name LIKE '%dose_events%'",
      );
      expect(indexes.map((row) => row['name']), {
        'ix_dose_events_medication_scheduled',
        'ix_dose_events_status_scheduled',
        'ix_dose_events_cancelled_scheduled',
      });
      expect(
        (await db.rawQuery('PRAGMA foreign_keys')).single['foreign_keys'],
        1,
      );
    },
  );

  test('upgrades a version-2 database and preserves medication data', () async {
    final legacyPath = '${directory.path}/version-two.sqlite';
    await database.close();
    final legacy = await databaseFactoryFfi.openDatabase(
      legacyPath,
      options: OpenDatabaseOptions(
        version: 2,
        onCreate: (db, version) async {
          await db.execute(
            'CREATE TABLE medications (id INTEGER PRIMARY KEY, status TEXT NOT NULL)',
          );
          await db.insert('medications', {'id': 42, 'status': 'active'});
        },
      ),
    );
    await legacy.close();

    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: legacyPath,
    );
    final db = await database.database;
    expect(await db.getVersion(), appDatabaseVersion);
    expect((await db.query('medications')).single['id'], 42);
    expect(await db.query('schedules'), isEmpty);
    expect(await db.query('dose_events'), isEmpty);
  });

  test(
    'schedule CRUD stores exact quantity, weekdays, and timestamps',
    () async {
      final first = await schedules.create(medicationId, _scheduleValues());
      final second = await schedules.create(
        medicationId,
        _scheduleValues(time: '18:30:00', days: ['tuesday'], quantity: '0.125'),
      );

      expect(first.id, isNot(second.id));
      expect(first.medicationId, medicationId);
      expect(first.doseQuantity, '1.25');
      expect(first.scheduledTime, '08:30:00');
      expect(first.recurrenceDays, ['monday', 'wednesday']);
      expect(first.startDate, DateTime(2026, 1, 5));
      expect(first.isActive, isTrue);
      expect(first.createdAt, isNotNull);
      expect(first.updatedAt, isNotNull);

      final updated = await schedules.update(
        first.id,
        _scheduleValues(
          time: '09:15:00',
          days: ['friday'],
          quantity: '2',
          startDate: '2026-01-09',
        ),
      );
      expect(updated.scheduledTime, '09:15:00');
      expect(updated.doseQuantity, '2');
      expect(updated.recurrenceDays, ['friday']);
      expect(updated.startDate, DateTime(2026, 1, 9));
      expect(updated.isActive, isTrue);
      expect(
        (await schedules.forMedication(medicationId)).map((item) => item.id),
        [updated.id, second.id],
      );
      expect((await schedules.list()).length, 2);

      final inactive = await schedules.setActive(first.id, false);
      expect(inactive.isActive, isFalse);
      expect((await schedules.get(first.id)).isActive, isFalse);
    },
  );

  test(
    'rejects invalid fields and invalid medication status transitions',
    () async {
      final invalid = [
        _scheduleValues(quantity: '0'),
        _scheduleValues(quantity: '1.0001'),
        _scheduleValues(quantity: '10000000'),
        _scheduleValues(time: '24:00:00'),
        _scheduleValues(unit: '  '),
        _scheduleValues(days: <String>[]),
        _scheduleValues(days: ['monday', 'monday']),
        _scheduleValues(days: ['holiday']),
        _scheduleValues(startDate: '2026-02-30'),
        _scheduleValues(startDate: '2026-02-02', endDate: '2026-02-01'),
      ];
      for (final values in invalid) {
        await expectLater(
          schedules.create(medicationId, values),
          throwsA(isA<ScheduleRepositoryException>()),
        );
      }

      final discontinued = await medications.create({
        'medicine_name': 'Discontinued example',
        'status': 'discontinued',
      });
      await expectLater(
        schedules.create(discontinued.id, _scheduleValues()),
        throwsA(
          isA<ScheduleRepositoryException>().having(
            (error) => error.code,
            'code',
            ScheduleRepositoryError.cannotActivate,
          ),
        ),
      );
      final schedule = await schedules.create(medicationId, _scheduleValues());
      await medications.changeStatus(medicationId, 'completed');
      await expectLater(
        schedules.setActive(schedule.id, true),
        throwsA(isA<ScheduleRepositoryException>()),
      );
      expect((await schedules.setActive(schedule.id, false)).isActive, isFalse);
    },
  );

  test(
    'deletes schedules without history and preserves schedules with history',
    () async {
      final removable = await schedules.create(medicationId, _scheduleValues());
      await schedules.delete(removable.id);
      await expectLater(
        schedules.get(removable.id),
        throwsA(isA<ScheduleRepositoryException>()),
      );

      final retained = await schedules.create(medicationId, _scheduleValues());
      final db = await database.database;
      final now = DateTime.utc(2026, 1, 5, 8, 30).toIso8601String();
      await db.insert('dose_events', {
        'schedule_id': retained.id,
        'medication_id': medicationId,
        'scheduled_at': now,
        'status': 'scheduled',
        'created_at': now,
        'updated_at': now,
      });
      await schedules.delete(retained.id);
      expect((await schedules.get(retained.id)).isActive, isFalse);
      expect(await db.query('dose_events'), hasLength(1));
    },
  );

  test(
    'foreign keys reject unrelated medication and schedule identifiers',
    () async {
      final db = await database.database;
      await expectLater(
        db.insert('schedules', {..._storedSchedule(), 'medication_id': 9999}),
        throwsA(isA<DatabaseException>()),
      );
      final schedule = await schedules.create(medicationId, _scheduleValues());
      final otherMedication = (await medications.create({
        'medicine_name': 'Other medicine',
      })).id;
      final now = DateTime.utc(2026, 1, 5, 8, 30).toIso8601String();
      await expectLater(
        db.insert('dose_events', {
          'schedule_id': schedule.id,
          'medication_id': otherMedication,
          'scheduled_at': now,
          'created_at': now,
          'updated_at': now,
        }),
        throwsA(isA<DatabaseException>()),
      );
    },
  );

  test('schedule data persists after closing and reopening database', () async {
    final created = await schedules.create(medicationId, _scheduleValues());
    await database.close();
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    schedules = ScheduleRepository(Future.value(database));
    final reopened = await schedules.get(created.id);
    expect(reopened.doseQuantity, created.doseQuantity);
    expect(reopened.recurrenceDays, created.recurrenceDays);
    expect(reopened.medicationId, medicationId);
  });
}

Map<String, dynamic> _medication() => {
  'medicine_name': 'Schedule test medicine',
  'status': 'active',
};

Map<String, dynamic> _scheduleValues({
  String time = '08:30:00',
  String quantity = '1.25',
  String unit = 'tablet',
  List<String> days = const ['monday', 'wednesday'],
  String startDate = '2026-01-05',
  String? endDate,
}) => {
  'scheduled_time': time,
  'dose_quantity': quantity,
  'dose_unit': unit,
  'recurrence_days': days,
  'start_date': startDate,
  'end_date': endDate,
};

Map<String, Object?> _storedSchedule() => {
  'scheduled_time': '08:30:00',
  'dose_quantity_milliunits': 1000,
  'dose_unit': 'tablet',
  'days_of_week': 1,
  'start_date': '2026-01-05',
  'is_active': 1,
  'created_at': '2026-01-05T00:00:00Z',
  'updated_at': '2026-01-05T00:00:00Z',
};
