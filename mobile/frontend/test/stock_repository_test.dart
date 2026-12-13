import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medimate_ai/core/database/app_database.dart';
import 'package:medimate_ai/core/database/database_providers.dart';
import 'package:medimate_ai/features/medications/data/medication_repository.dart';
import 'package:medimate_ai/features/medications/data/schedule_repository.dart';
import 'package:medimate_ai/features/medications/data/stock_repository.dart';
import 'package:medimate_ai/features/medications/data/stock_repository_exception.dart';
import 'package:medimate_ai/features/medications/providers.dart';
import 'package:medimate_ai/features/profile/data/profile_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory directory;
  late String databasePath;
  late AppDatabase database;
  late MedicationRepository medications;
  late ScheduleRepository schedules;
  late StockRepository stock;
  late int medicationId;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('medimate-stock-');
    databasePath = '${directory.path}/stock.sqlite';
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    medications = MedicationRepository(Future.value(database));
    schedules = ScheduleRepository(Future.value(database));
    stock = StockRepository(
      Future.value(database),
      clock: () => DateTime.utc(2026, 1, 5, 12),
    );
    medicationId = (await medications.create({
      'medicine_name': 'Stock test medicine',
    })).id;
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  test(
    'schema v6 adds medication stock settings and ledger constraints',
    () async {
      final db = await database.database;
      expect(await db.getVersion(), appDatabaseVersion);
      final medicationColumns = await db.rawQuery(
        'PRAGMA table_info(medications)',
      );
      expect(
        medicationColumns.map((column) => column['name']),
        containsAll(['stock_unit', 'low_stock_threshold_milliunits']),
      );
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'stock_transactions'",
      );
      expect(tables, hasLength(1));
      await expectLater(
        db.insert('stock_transactions', {
          'medication_id': 999,
          'transaction_type': 'addition',
          'quantity_milliunits': 1000,
          'unit': 'tablet',
          'created_at': '2026-01-05T12:00:00.000Z',
        }),
        throwsA(isA<DatabaseException>()),
      );
    },
  );

  test('upgrades a v3 database without losing medication rows', () async {
    await database.close();
    databasePath = '${directory.path}/legacy-v3.sqlite';
    final legacy = await databaseFactoryFfi.openDatabase(
      databasePath,
      options: OpenDatabaseOptions(
        version: 3,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE medications (id INTEGER PRIMARY KEY, medicine_name TEXT NOT NULL)',
          );
          await db.execute(
            'CREATE TABLE schedules (id INTEGER PRIMARY KEY, medication_id INTEGER NOT NULL)',
          );
          await db.execute(
            'CREATE TABLE dose_events (id INTEGER PRIMARY KEY, schedule_id INTEGER NOT NULL, medication_id INTEGER NOT NULL)',
          );
        },
      ),
    );
    await legacy.insert('medications', {
      'id': medicationId,
      'medicine_name': 'Stock test medicine',
    });
    await legacy.close();

    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    final db = await database.database;
    expect(await db.getVersion(), appDatabaseVersion);
    expect(
      (await db.query('medications')).single['medicine_name'],
      'Stock test medicine',
    );
    expect(await db.query('stock_transactions'), isEmpty);
  });

  test(
    'records precise additions and signed adjustments as a derived balance',
    () async {
      await stock.addTransaction(
        medicationId,
        transactionType: 'initial_stock',
        quantity: '30',
        quantityUnit: 'tablet',
      );
      await stock.addTransaction(
        medicationId,
        transactionType: 'addition',
        quantity: '10',
        quantityUnit: 'TABLET',
        reason: 'Refill',
      );
      await stock.addTransaction(
        medicationId,
        transactionType: 'adjustment',
        quantity: '-1.125',
        quantityUnit: 'tablet',
        reason: 'Inventory correction',
      );

      final summary = await stock.get(medicationId);
      expect(summary.currentQuantity, '38.875');
      expect(summary.quantityUnit, 'tablet');
      expect(summary.stockStatus, 'sufficient');
      final history = await stock.transactions(medicationId);
      expect(history.map((entry) => entry.transactionType), [
        'initial_stock',
        'addition',
        'adjustment',
      ]);
      expect(history.last.quantity, '-1.125');
      expect(history.last.reason, 'Inventory correction');
    },
  );

  test(
    'prevents duplicate initial stock, unit changes and negative balances',
    () async {
      await stock.addTransaction(
        medicationId,
        transactionType: 'initial_stock',
        quantity: '2',
        quantityUnit: 'tablet',
      );
      await expectLater(
        stock.addTransaction(
          medicationId,
          transactionType: 'initial_stock',
          quantity: '1',
          quantityUnit: 'tablet',
        ),
        throwsA(
          isA<StockRepositoryException>().having(
            (error) => error.code,
            'code',
            StockRepositoryError.initialStockAlreadyRecorded,
          ),
        ),
      );
      await expectLater(
        stock.addTransaction(
          medicationId,
          transactionType: 'adjustment',
          quantity: '-2.001',
          quantityUnit: 'tablet',
        ),
        throwsA(isA<StockRepositoryException>()),
      );
      await expectLater(
        stock.addTransaction(
          medicationId,
          transactionType: 'addition',
          quantity: '1',
          quantityUnit: 'capsule',
        ),
        throwsA(
          isA<StockRepositoryException>().having(
            (error) => error.code,
            'code',
            StockRepositoryError.unitConflict,
          ),
        ),
      );
      await expectLater(
        stock.updateSettings(
          medicationId,
          quantityUnit: 'capsule',
          lowStockThreshold: '1',
        ),
        throwsA(isA<StockRepositoryException>()),
      );
      expect((await stock.get(medicationId)).currentQuantity, '2');
    },
  );

  test('validates precision, units, signs and nonzero adjustments', () async {
    for (final (type, quantity) in [
      ('initial_stock', '0'),
      ('addition', '-1'),
      ('adjustment', '0'),
      ('addition', '1.0001'),
      ('addition', '1000000000'),
    ]) {
      await expectLater(
        stock.addTransaction(
          medicationId,
          transactionType: type,
          quantity: quantity,
          quantityUnit: 'tablet',
        ),
        throwsA(isA<StockRepositoryException>()),
      );
    }
    await expectLater(
      stock.addTransaction(
        medicationId,
        transactionType: 'addition',
        quantity: '1',
        quantityUnit: '  ',
      ),
      throwsA(isA<StockRepositoryException>()),
    );
    await expectLater(
      stock.updateSettings(
        medicationId,
        quantityUnit: 'tablet',
        lowStockThreshold: '-0.1',
      ),
      throwsA(isA<StockRepositoryException>()),
    );
  });

  test('calculates low-stock states and only estimates from matching active schedules', () async {
    await stock.updateSettings(
      medicationId,
      quantityUnit: 'tablet',
      lowStockThreshold: '5',
    );
    expect((await stock.get(medicationId)).stockStatus, 'unknown');
    await stock.addTransaction(
      medicationId,
      transactionType: 'initial_stock',
      quantity: '3',
      quantityUnit: 'tablet',
    );
    await schedules.create(medicationId, {
      'scheduled_time': '08:00:00',
      'dose_quantity': '1.25',
      'dose_unit': 'tablet',
      'recurrence_days': [
        'monday',
        'tuesday',
        'wednesday',
        'thursday',
        'friday',
        'saturday',
        'sunday',
      ],
      'start_date': '2026-01-05',
    });
    final summary = await stock.get(medicationId);
    expect(summary.stockStatus, 'low');
    expect(summary.estimatedDaysRemaining, '2.4');
    expect(summary.estimatedRunOutDate, DateTime.utc(2026, 1, 8));
    expect((await stock.lowStock()).single.medicationId, medicationId);

    final mismatchId = (await medications.create({
      'medicine_name': 'Different unit medicine',
    })).id;
    await stock.addTransaction(
      mismatchId,
      transactionType: 'initial_stock',
      quantity: '3',
      quantityUnit: 'capsule',
    );
    await schedules.create(mismatchId, {
      'scheduled_time': '08:00:00',
      'dose_quantity': '1',
      'dose_unit': 'tablet',
      'recurrence_days': ['monday'],
      'start_date': '2026-01-05',
    });
    expect((await stock.get(mismatchId)).estimatedDaysRemaining, isNull);
  });

  test(
    'low-stock status includes zero and excludes terminal medications',
    () async {
      await stock.updateSettings(
        medicationId,
        quantityUnit: 'tablet',
        lowStockThreshold: '5',
      );
      await stock.addTransaction(
        medicationId,
        transactionType: 'initial_stock',
        quantity: '1',
        quantityUnit: 'tablet',
      );
      await stock.addTransaction(
        medicationId,
        transactionType: 'adjustment',
        quantity: '-1',
        quantityUnit: 'tablet',
      );
      expect((await stock.get(medicationId)).stockStatus, 'out_of_stock');

      final completedId = (await medications.create({
        'medicine_name': 'Completed medicine',
        'status': 'completed',
      })).id;
      await stock.updateSettings(
        completedId,
        quantityUnit: 'tablet',
        lowStockThreshold: '5',
      );
      await stock.addTransaction(
        completedId,
        transactionType: 'initial_stock',
        quantity: '1',
        quantityUnit: 'tablet',
      );
      expect((await stock.lowStock()).map((item) => item.medicationId), [
        medicationId,
      ]);
    },
  );

  test('low-stock Riverpod provider reads from the local database', () async {
    await stock.updateSettings(
      medicationId,
      quantityUnit: 'tablet',
      lowStockThreshold: '5',
    );
    await stock.addTransaction(
      medicationId,
      transactionType: 'initial_stock',
      quantity: '2',
      quantityUnit: 'tablet',
    );
    final container = ProviderContainer(
      overrides: [localDatabaseProvider.overrideWith((ref) async => database)],
    );
    addTearDown(container.dispose);

    final lowStockItems = await container.read(lowStockProvider.future);
    expect(lowStockItems.single.medicationId, medicationId);
    expect(lowStockItems.single.currentQuantity, '2');
  });

  test('ledger and settings persist after database reopen', () async {
    await stock.updateSettings(
      medicationId,
      quantityUnit: 'tablet',
      lowStockThreshold: '2.5',
    );
    await stock.addTransaction(
      medicationId,
      transactionType: 'initial_stock',
      quantity: '8.125',
      quantityUnit: 'tablet',
    );
    await database.close();
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    stock = StockRepository(
      Future.value(database),
      clock: () => DateTime.utc(2026, 1, 5, 12),
    );
    final saved = await stock.get(medicationId);
    expect(saved.currentQuantity, '8.125');
    expect(saved.lowStockThreshold, '2.5');
    expect((await stock.transactions(medicationId)), hasLength(1));
  });

  test('changing a profile timezone changes estimate calendar dates', () async {
    stock = StockRepository(
      Future.value(database),
      clock: () => DateTime.utc(2026, 1, 6, 3),
    );
    final profile = ProfileRepository(Future.value(database));
    await profile.saveProfile(timezone: 'America/Los_Angeles');
    await stock.updateSettings(
      medicationId,
      quantityUnit: 'tablet',
      lowStockThreshold: '10',
    );
    await stock.addTransaction(
      medicationId,
      transactionType: 'initial_stock',
      quantity: '1',
      quantityUnit: 'tablet',
    );
    await schedules.create(medicationId, {
      'scheduled_time': '08:00:00',
      'dose_quantity': '1',
      'dose_unit': 'tablet',
      'recurrence_days': ['tuesday'],
      'start_date': '2026-01-06',
    });
    expect((await stock.get(medicationId)).estimatedDaysRemaining, isNull);
    await profile.saveProfile(timezone: 'Asia/Tokyo');
    expect((await stock.get(medicationId)).estimatedDaysRemaining, isNotNull);
  });
}
