import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medimate_ai/core/database/app_database.dart';
import 'package:medimate_ai/core/database/database_providers.dart';
import 'package:medimate_ai/features/profile/data/profile_repository.dart';
import 'package:medimate_ai/features/profile/data/profile_repository_exception.dart';
import 'package:medimate_ai/features/profile/providers.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory directory;
  late AppDatabase database;
  late ProfileRepository repository;
  late String databasePath;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('medimate-profile-test-');
    databasePath = '${directory.path}/test.sqlite';
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    repository = ProfileRepository(Future.value(database));
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  test(
    'fresh database creates all migrated tables at current schema version',
    () async {
      final db = await database.database;
      expect(await db.getVersion(), appDatabaseVersion);
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
      );
      expect(tables.map((row) => row['name']), [
        'allergies',
        'chat_messages',
        'chat_sessions',
        'conditions',
        'dose_event_status_history',
        'dose_events',
        'knowledge_chunks',
        'knowledge_documents',
        'medication_identity_resolutions',
        'medications',
        'prescription_items',
        'prescriptions',
        'profile',
        'rxnorm_lookup_cache',
        'schedules',
        'stock_transactions',
      ]);
    },
  );

  test(
    'upgrades an empty version-zero database and reopens saved data',
    () async {
      final oldDatabasePath = '${directory.path}/version-zero.sqlite';
      await database.close();
      final oldDatabase = await databaseFactoryFfi.openDatabase(
        oldDatabasePath,
      );
      await oldDatabase.close();

      database = await AppDatabase.open(
        factory: databaseFactoryFfi,
        databasePath: oldDatabasePath,
      );
      repository = ProfileRepository(Future.value(database));
      await repository.saveProfile(
        fullName: 'Taylor Example',
        dateOfBirth: '1990-04-03',
        sex: 'female',
        timezone: 'Asia/Kolkata',
      );
      await repository.saveAllergy(name: 'Pollen', reaction: 'Sneezing');
      await repository.saveCondition(name: 'Asthma');
      await database.close();

      database = await AppDatabase.open(
        factory: databaseFactoryFfi,
        databasePath: oldDatabasePath,
      );
      repository = ProfileRepository(Future.value(database));
      final overview = await repository.load();
      expect(overview.profile?.fullName, 'Taylor Example');
      expect(overview.profile?.timezone, 'Asia/Kolkata');
      expect(overview.allergies.single.name, 'Pollen');
      expect(overview.conditions.single.name, 'Asthma');
      expect(await (await database.database).getVersion(), appDatabaseVersion);
    },
  );

  test(
    'profile is created once and subsequent saves update singleton row',
    () async {
      final first = await repository.saveProfile(
        fullName: 'Taylor Example',
        dateOfBirth: '1990-04-03',
        sex: 'female',
        timezone: 'Asia/Kolkata',
      );
      final updated = await repository.saveProfile(
        fullName: 'Taylor Updated',
        timezone: 'UTC',
      );
      expect(first.id, 1);
      expect(updated.id, 1);
      expect(updated.fullName, 'Taylor Updated');
      expect(updated.dateOfBirth, isNull);
      expect(updated.timezone, 'UTC');
      expect(await (await database.database).query('profile'), hasLength(1));
    },
  );

  test(
    'profile providers read profile records from the local database',
    () async {
      await repository.saveProfile(
        fullName: 'Taylor Example',
        timezone: 'Asia/Kolkata',
      );
      await repository.saveAllergy(name: 'Pollen');
      await repository.saveCondition(name: 'Asthma');
      final container = ProviderContainer(
        overrides: [
          localDatabaseProvider.overrideWith((ref) => Future.value(database)),
        ],
      );
      addTearDown(container.dispose);

      final overview = await container.read(profileOverviewProvider.future);
      expect(overview.profile?.fullName, 'Taylor Example');
      expect(overview.allergies.single.name, 'Pollen');
      expect(overview.conditions.single.name, 'Asthma');
    },
  );

  test('profile validates dates, lengths and IANA timezone', () async {
    await expectLater(
      repository.saveProfile(timezone: 'not/a-zone'),
      throwsA(
        isA<ProfileRepositoryException>().having(
          (error) => error.error,
          'error',
          ProfileRepositoryError.invalidInput,
        ),
      ),
    );
    await expectLater(
      repository.saveProfile(timezone: 'UTC', dateOfBirth: '2024-02-31'),
      throwsA(isA<ProfileRepositoryException>()),
    );
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    final futureDate =
        '${tomorrow.year.toString().padLeft(4, '0')}-'
        '${tomorrow.month.toString().padLeft(2, '0')}-'
        '${tomorrow.day.toString().padLeft(2, '0')}';
    await expectLater(
      repository.saveProfile(timezone: 'UTC', dateOfBirth: futureDate),
      throwsA(isA<ProfileRepositoryException>()),
    );
  });

  test('profile table enforces singleton ID', () async {
    final db = await database.database;
    await expectLater(
      db.insert('profile', {
        'id': 2,
        'timezone': 'UTC',
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }),
      throwsA(isA<DatabaseException>()),
    );
  });

  test('allergy supports create, list, update and delete', () async {
    final allergy = await repository.saveAllergy(
      name: ' Pollen ',
      reaction: 'Sneezing',
      severity: 'mild',
      notes: 'Seasonal',
    );
    expect(allergy.name, 'Pollen');
    expect(allergy.reaction, 'Sneezing');
    expect(allergy.severity, 'mild');
    expect(allergy.notes, 'Seasonal');
    expect((await repository.allergies()).single.id, allergy.id);

    final updated = await repository.saveAllergy(
      id: allergy.id,
      name: 'Pollen',
      reaction: 'Itching',
      severity: 'moderate',
    );
    expect(updated.reaction, 'Itching');
    expect(updated.notes, isNull);
    await repository.deleteAllergy(allergy.id);
    expect(await repository.allergies(), isEmpty);
  });

  test(
    'allergy duplicate check is case-insensitive and permits self-update',
    () async {
      final allergy = await repository.saveAllergy(name: 'Pollen');
      await expectLater(
        repository.saveAllergy(name: '  pOlLeN  '),
        throwsA(
          isA<ProfileRepositoryException>().having(
            (error) => error.error,
            'error',
            ProfileRepositoryError.duplicateAllergy,
          ),
        ),
      );
      expect(
        (await repository.saveAllergy(id: allergy.id, name: 'POLLEN')).id,
        allergy.id,
      );
    },
  );

  test('allergy rejects invalid names and unsupported values', () async {
    for (final name in ['', '   ', 'x' * 201]) {
      await expectLater(
        repository.saveAllergy(name: name),
        throwsA(isA<ProfileRepositoryException>()),
      );
    }
    await expectLater(
      repository.saveAllergy(name: 'Pollen', severity: 'critical'),
      throwsA(isA<ProfileRepositoryException>()),
    );
    await expectLater(
      repository.saveAllergy(name: 'Pollen', notes: 'x' * 5001),
      throwsA(isA<ProfileRepositoryException>()),
    );
  });

  test('condition supports create, list, update and delete', () async {
    final condition = await repository.saveCondition(
      name: 'Asthma',
      notes: 'User-entered record',
      diagnosedDate: '2010-05-01',
    );
    expect(condition.notes, 'User-entered record');
    expect(condition.diagnosedDate, '2010-05-01');
    expect((await repository.conditions()).single.id, condition.id);

    final updated = await repository.saveCondition(
      id: condition.id,
      name: 'Asthma',
      notes: 'Updated notes',
    );
    expect(updated.notes, 'Updated notes');
    expect(updated.diagnosedDate, isNull);
    await repository.deleteCondition(condition.id);
    expect(await repository.conditions(), isEmpty);
  });

  test('condition duplicate check is case-insensitive', () async {
    await repository.saveCondition(name: 'Asthma');
    await expectLater(
      repository.saveCondition(name: 'ASTHMA'),
      throwsA(
        isA<ProfileRepositoryException>().having(
          (error) => error.error,
          'error',
          ProfileRepositoryError.duplicateCondition,
        ),
      ),
    );
  });

  test('condition rejects invalid names, dates and notes', () async {
    await expectLater(
      repository.saveCondition(name: ' '),
      throwsA(isA<ProfileRepositoryException>()),
    );
    await expectLater(
      repository.saveCondition(name: 'Asthma', diagnosedDate: 'not-a-date'),
      throwsA(isA<ProfileRepositoryException>()),
    );
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    final futureDate =
        '${tomorrow.year.toString().padLeft(4, '0')}-'
        '${tomorrow.month.toString().padLeft(2, '0')}-'
        '${tomorrow.day.toString().padLeft(2, '0')}';
    await expectLater(
      repository.saveCondition(name: 'Asthma', diagnosedDate: futureDate),
      throwsA(isA<ProfileRepositoryException>()),
    );
    await expectLater(
      repository.saveCondition(name: 'Asthma', notes: 'x' * 5001),
      throwsA(isA<ProfileRepositoryException>()),
    );
  });

  test('foreign keys are enabled and enforced on each connection', () async {
    final db = await database.database;
    expect(
      (await db.rawQuery('PRAGMA foreign_keys')).single['foreign_keys'],
      1,
    );
    await db.execute('CREATE TABLE test_parent (id INTEGER PRIMARY KEY)');
    await db.execute('''
      CREATE TABLE test_child (
        parent_id INTEGER REFERENCES test_parent(id)
      )
    ''');
    await expectLater(
      db.insert('test_child', {'parent_id': 999}),
      throwsA(isA<DatabaseException>()),
    );
  });

  test('failed transaction rolls back every write', () async {
    await expectLater(
      database.transaction((transaction) async {
        await transaction.insert('profile', {
          'id': 1,
          'timezone': 'UTC',
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        });
        throw StateError('synthetic write failure');
      }),
      throwsA(isA<StateError>()),
    );
    expect(await repository.profile(), isNull);
  });
}
