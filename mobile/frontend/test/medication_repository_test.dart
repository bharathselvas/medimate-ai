import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medimate_ai/core/database/app_database.dart';
import 'package:medimate_ai/core/database/database_providers.dart';
import 'package:medimate_ai/features/medications/data/medication_repository.dart';
import 'package:medimate_ai/features/medications/data/medication_repository_exception.dart';
import 'package:medimate_ai/features/medications/providers.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory directory;
  late String databasePath;
  late AppDatabase database;
  late MedicationRepository repository;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('medimate-medication-');
    databasePath = '${directory.path}/test.sqlite';
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    repository = MedicationRepository(Future.value(database));
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  test(
    'schema version 6 creates prescription, medication and stock tables',
    () async {
      final db = await database.database;
      expect(await db.getVersion(), appDatabaseVersion);
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'medications'",
      );
      expect(tables, hasLength(1));
      final indexes = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'ix_medications_%'",
      );
      expect(indexes, hasLength(3));
    },
  );

  test('upgrades a version-1 database without changing profile data', () async {
    final legacyPath = '${directory.path}/version-one.sqlite';
    await database.close();
    final legacy = await databaseFactoryFfi.openDatabase(
      legacyPath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE profile (
              id INTEGER NOT NULL PRIMARY KEY CHECK (id = 1),
              full_name TEXT,
              date_of_birth TEXT,
              sex TEXT,
              timezone TEXT NOT NULL DEFAULT 'UTC',
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE allergies (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL,
              normalized_name TEXT NOT NULL UNIQUE,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE conditions (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL,
              normalized_name TEXT NOT NULL UNIQUE,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL
            )
          ''');
          final now = DateTime.utc(2026, 12, 8).toIso8601String();
          await db.insert('profile', {
            'id': 1,
            'full_name': 'Preserved profile',
            'timezone': 'UTC',
            'created_at': now,
            'updated_at': now,
          });
        },
      ),
    );
    await legacy.close();

    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: legacyPath,
    );
    repository = MedicationRepository(Future.value(database));
    expect(await (await database.database).getVersion(), appDatabaseVersion);
    expect(
      (await (await database.database).query('profile')).single['full_name'],
      'Preserved profile',
    );
    expect(await repository.list(), isEmpty);
  });

  test(
    'create and retrieve preserve fields, ingredients and exact dosage',
    () async {
      final medication = await repository.create({
        'medicine_name': '  Example brand ',
        'generic_name': 'Example generic',
        'active_ingredients': [
          {
            'name': 'Example ingredient',
            'provider_identifier': 'RX123',
            'provider_key': 'rxnorm',
            'term_type': 'IN',
            'source_url': 'https://example.test/term/RX123',
            'provider_version': '2026-01',
          },
        ],
        'strength': '10 mg',
        'dosage': '2.125',
        'dosage_unit': 'tablet',
        'route': 'ORAL',
        'frequency': 'once daily',
        'instructions': 'Take with water',
        'start_date': '2026-01-02',
        'end_date': '2026-12-31',
        'status': 'active',
      });

      expect(medication.name, 'Example brand');
      expect(medication.genericName, 'Example generic');
      expect(
        medication.activeIngredients?.single['provider_identifier'],
        'RX123',
      );
      expect(medication.dosage, '2.125');
      expect(medication.route, 'oral');
      expect(medication.instructions, 'Take with water');
      expect(medication.startDate, DateTime(2026, 1, 2));
      expect(medication.status, 'active');
      expect(medication.createdAt?.isUtc, isTrue);
      expect(medication.updatedAt?.isUtc, isTrue);
      expect(medication.discontinuedAt, isNull);
      expect((await repository.get(medication.id)).name, 'Example brand');
    },
  );

  test(
    'update persists edits without changing status or discontinuation history',
    () async {
      final created = await repository.create({
        ..._values,
        'status': 'discontinued',
      });
      final originalTimestamp = created.discontinuedAt;
      final updated = await repository.update(created.id, {
        'medicine_name': 'Updated name',
        'dosage': '0.125',
      });

      expect(updated.name, 'Updated name');
      expect(updated.genericName, 'Generic example');
      expect(updated.dosage, '0.125');
      expect(updated.status, 'discontinued');
      expect(updated.discontinuedAt, originalTimestamp);
    },
  );

  test(
    'status transitions preserve then clear discontinued timestamp',
    () async {
      var medication = await repository.create(_values);
      medication = await repository.changeStatus(medication.id, 'discontinued');
      final firstDiscontinuedAt = medication.discontinuedAt;
      expect(firstDiscontinuedAt, isNotNull);
      expect(firstDiscontinuedAt!.isUtc, isTrue);

      medication = await repository.changeStatus(medication.id, 'discontinued');
      expect(medication.discontinuedAt, firstDiscontinuedAt);

      medication = await repository.changeStatus(medication.id, 'paused');
      expect(medication.status, 'paused');
      expect(medication.discontinuedAt, isNull);

      medication = await repository.changeStatus(medication.id, 'discontinued');
      expect(medication.discontinuedAt, isNotNull);
      expect(medication.discontinuedAt, isNot(firstDiscontinuedAt));
    },
  );

  test('creating an already discontinued medication sets timestamp', () async {
    final medication = await repository.create({
      ..._values,
      'status': 'discontinued',
    });
    expect(medication.status, 'discontinued');
    expect(medication.discontinuedAt, isNotNull);
  });

  test(
    'search is case-insensitive and status filters are applied locally',
    () async {
      await repository.create(_values);
      await repository.create({
        ..._values,
        'medicine_name': 'Second brand',
        'generic_name': 'Other ingredient',
        'status': 'paused',
      });

      expect(
        (await repository.list(search: 'GENERIC')).single.name,
        'Example brand',
      );
      expect(
        (await repository.list(status: 'paused')).single.name,
        'Second brand',
      );
      expect(await repository.list(status: 'completed'), isEmpty);
      expect(await repository.list(search: r'%'), isEmpty);
    },
  );

  test(
    'validates required fields, route, status, dosage and date range',
    () async {
      final invalidCases = [
        <String, dynamic>{..._values, 'medicine_name': '  '},
        <String, dynamic>{..._values, 'generic_name': ''},
        <String, dynamic>{..._values, 'route': 'intravenous'},
        <String, dynamic>{..._values, 'dosage': '0'},
        <String, dynamic>{..._values, 'dosage': '-1'},
        <String, dynamic>{..._values, 'dosage': '1.1234'},
        <String, dynamic>{..._values, 'dosage': '10000000'},
        <String, dynamic>{..._values, 'start_date': '2026-02-30'},
        <String, dynamic>{
          ..._values,
          'start_date': '2026-06-02',
          'end_date': '2026-06-01',
        },
        <String, dynamic>{..._values, 'status': 'unknown'},
        <String, dynamic>{..._values, 'instructions': 'x' * 5001},
      ];
      for (final values in invalidCases) {
        await expectLater(
          repository.create(values),
          throwsA(isA<MedicationRepositoryException>()),
        );
      }
      expect(await repository.list(), isEmpty);
    },
  );

  test(
    'hard delete is prohibited and never removes medication history',
    () async {
      final medication = await repository.create(_values);
      final db = await database.database;
      await db.execute('''
      CREATE TABLE medication_history_test (
        id INTEGER PRIMARY KEY,
        medication_id INTEGER NOT NULL REFERENCES medications(id) ON DELETE RESTRICT
      )
    ''');
      await db.insert('medication_history_test', {
        'id': 1,
        'medication_id': medication.id,
      });

      await expectLater(
        repository.delete(medication.id),
        throwsA(
          isA<MedicationRepositoryException>().having(
            (error) => error.error,
            'error',
            MedicationRepositoryError.deletionNotPermitted,
          ),
        ),
      );
      expect((await repository.get(medication.id)).name, 'Example brand');
      expect(
        (await db.rawQuery('PRAGMA foreign_keys')).single['foreign_keys'],
        1,
      );
      await expectLater(
        db.delete('medications', where: 'id = ?', whereArgs: [medication.id]),
        throwsA(isA<DatabaseException>()),
      );
    },
  );

  test('medication records persist after database close and reopen', () async {
    await repository.create(_values);
    await database.close();
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    repository = MedicationRepository(Future.value(database));

    final reopened = await repository.list();
    expect(reopened.single.name, 'Example brand');
    expect(reopened.single.dosage, '1.25');
    expect(reopened.single.activeIngredients?.single['name'], 'Ingredient');
  });

  test('Riverpod medication provider uses local SQLite', () async {
    await repository.create(_values);
    final container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((ref) => Future.value(database)),
      ],
    );
    addTearDown(container.dispose);

    final medications = await container.read(medicationsProvider.future);
    expect(medications.single.name, 'Example brand');
  });
}

final _values = <String, dynamic>{
  'medicine_name': 'Example brand',
  'generic_name': 'Generic example',
  'active_ingredients': [
    {'name': 'Ingredient', 'provider_identifier': 'RX123'},
  ],
  'strength': '25 mg',
  'dosage': '1.25',
  'dosage_unit': 'tablet',
  'route': 'oral',
  'frequency': 'once daily',
  'instructions': '',
  'start_date': '2026-01-01',
  'end_date': null,
};
