import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:medimate_ai/core/database/app_database.dart';
import 'package:medimate_ai/features/home/data/dose_event_repository.dart';
import 'package:medimate_ai/features/home/data/dose_event_repository_exception.dart';
import 'package:medimate_ai/features/medications/data/medication_repository.dart';
import 'package:medimate_ai/features/medications/data/schedule_repository.dart';
import 'package:medimate_ai/features/medications/data/stock_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory directory;
  late String databasePath;
  late AppDatabase database;
  late MedicationRepository medications;
  late ScheduleRepository schedules;
  late StockRepository stock;
  late DoseEventRepository events;
  late int medicationId;
  late int eventId;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'medimate-dose-tracking-',
    );
    databasePath = '${directory.path}/doses.sqlite';
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    medications = MedicationRepository(Future.value(database));
    schedules = ScheduleRepository(Future.value(database));
    stock = StockRepository(
      Future.value(database),
      clock: () => DateTime.utc(2026, 1, 5, 9),
    );
    events = DoseEventRepository(
      Future.value(database),
      stockRepository: stock,
      clock: () => DateTime.utc(2026, 1, 5, 9),
    );
    medicationId = (await medications.create({
      'medicine_name': 'Dose tracking medicine',
    })).id;
    await schedules.create(medicationId, {
      'scheduled_time': '08:00:00',
      'dose_quantity': '1.25',
      'dose_unit': 'tablet',
      'recurrence_days': ['monday'],
      'start_date': '2026-01-05',
    });
    await events.generate(
      startDate: DateTime(2026, 1, 5),
      endDate: DateTime(2026, 1, 5),
    );
    eventId = (await events.list()).single.id;
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  Future<void> recordStock(String quantity) async {
    await stock.addTransaction(
      medicationId,
      transactionType: 'initial_stock',
      quantity: quantity,
      quantityUnit: 'tablet',
    );
  }

  test(
    'Skipped and Missed do not affect stock; Taken records UTC actual time',
    () async {
      await recordStock('10');
      final skipped = await events.updateStatus(eventId, 'skipped');
      expect(skipped.status, 'skipped');
      expect(skipped.actualTakenAt, isNull);
      final missed = await events.updateStatus(eventId, 'missed');
      expect(missed.status, 'missed');
      expect(missed.actualTakenAt, isNull);
      expect((await stock.get(medicationId)).currentQuantity, '10');

      final taken = await events.updateStatus(eventId, 'taken');
      expect(taken.status, 'taken');
      expect(taken.actualTakenAt, DateTime.utc(2026, 1, 5, 9));
      expect((await stock.get(medicationId)).currentQuantity, '8.75');
      final history = await stock.transactions(medicationId);
      expect(history.map((item) => item.transactionType), [
        'initial_stock',
        'dose_deduction',
      ]);
    },
  );

  test(
    'repeated status actions are idempotent and preserve taken time',
    () async {
      await recordStock('10');
      final first = await events.updateStatus(eventId, 'taken');
      final repeated = await events.updateStatus(eventId, 'taken');
      expect(repeated.actualTakenAt, first.actualTakenAt);
      expect((await stock.get(medicationId)).currentQuantity, '8.75');
      expect(
        (await stock.transactions(medicationId))
            .where((item) => item.transactionType == 'dose_deduction'),
        hasLength(1),
      );

      final correctedTime = DateTime.utc(2026, 1, 5, 8, 15);
      final corrected = await events.updateStatus(
        eventId,
        'taken',
        actualTakenAt: correctedTime,
      );
      expect(corrected.actualTakenAt, correctedTime);
      expect((await stock.get(medicationId)).currentQuantity, '8.75');
    },
  );

  test(
    'correcting Taken reverses once and retaking creates one new deduction',
    () async {
      await recordStock('10');
      await events.updateStatus(eventId, 'taken');
      await events.updateStatus(eventId, 'skipped');
      await events.updateStatus(eventId, 'skipped');
      expect((await events.get(eventId)).actualTakenAt, isNull);
      expect((await stock.get(medicationId)).currentQuantity, '10');
      await events.updateStatus(eventId, 'taken');
      expect((await stock.get(medicationId)).currentQuantity, '8.75');

      final history = await stock.transactions(medicationId);
      expect(history.map((item) => item.transactionType), [
        'initial_stock',
        'dose_deduction',
        'dose_reversal',
        'dose_deduction',
      ]);
      expect(history[1].doseEventId, eventId);
      expect(history[2].doseEventId, eventId);
      expect(history[2].reversalOfId, history[1].id);
    },
  );

  test(
    'rejects unknown status, future actual time and actual time on non-Taken',
    () async {
      await recordStock('10');
      await expectLater(
        events.updateStatus(eventId, 'invalid'),
        throwsA(
          isA<DoseEventRepositoryException>().having(
            (error) => error.code,
            'code',
            DoseEventRepositoryError.unsupportedStatus,
          ),
        ),
      );
      await expectLater(
        events.updateStatus(
          eventId,
          'taken',
          actualTakenAt: DateTime.utc(2026, 1, 6),
        ),
        throwsA(isA<DoseEventRepositoryException>()),
      );
      await expectLater(
        events.updateStatus(
          eventId,
          'skipped',
          actualTakenAt: DateTime.utc(2026, 1, 5, 8),
        ),
        throwsA(isA<DoseEventRepositoryException>()),
      );
      expect((await events.get(eventId)).status, 'scheduled');
      expect((await stock.get(medicationId)).currentQuantity, '10');
    },
  );

  test('insufficient stock never blocks recording a dose as taken', () async {
    await recordStock('1');
    final taken = await events.updateStatus(eventId, 'taken');
    expect(taken.status, 'taken');
    expect(taken.inventoryIssueCode, 'insufficientStock');
    expect((await stock.get(medicationId)).currentQuantity, '1');
    expect(await stock.transactions(medicationId), hasLength(1));

    await stock.addTransaction(
      medicationId,
      transactionType: 'addition',
      quantity: '10',
      quantityUnit: 'tablet',
    );
    final retried = await events.updateStatus(eventId, 'taken');
    expect(retried.status, 'taken');
    expect(retried.inventoryIssueCode, isNull);
    expect((await stock.get(medicationId)).currentQuantity, '9.75');
    expect(
      (await stock.transactions(medicationId))
          .where((item) => item.transactionType == 'dose_deduction'),
      hasLength(1),
    );
  });

  test(
    'dose update failure preserves both its previous status and inventory',
    () async {
      await recordStock('10');
      final db = await database.database;
      await db.execute('''
      CREATE TRIGGER reject_dose_update
      BEFORE UPDATE OF status ON dose_events
      BEGIN
        SELECT RAISE(ABORT, 'forced dose update failure');
      END
    ''');
      await expectLater(
        events.updateStatus(eventId, 'taken'),
        throwsA(isA<DatabaseException>()),
      );
      expect((await events.get(eventId)).status, 'scheduled');
      expect((await stock.get(medicationId)).currentQuantity, '10');
      expect(await stock.transactions(medicationId), hasLength(1));
    },
  );

  test(
    'reversal failure preserves dose correction and reports inventory issue',
    () async {
      await recordStock('10');
      await events.updateStatus(eventId, 'taken');
      final db = await database.database;
      await db.execute('''
      CREATE TRIGGER reject_reversal
      BEFORE INSERT ON stock_transactions
      WHEN NEW.transaction_type = 'dose_reversal'
      BEGIN
        SELECT RAISE(ABORT, 'forced reversal failure');
      END
    ''');
      final corrected = await events.updateStatus(eventId, 'skipped');
      expect(corrected.status, 'skipped');
      expect(corrected.inventoryIssueCode, 'inventory_update_failed');
      expect((await stock.get(medicationId)).currentQuantity, '8.75');
      expect(await stock.transactions(medicationId), hasLength(2));
    },
  );

  test(
    'unknown and mismatched inventory do not block adherence status',
    () async {
      final unknown = await events.updateStatus(eventId, 'taken');
      expect(unknown.status, 'taken');
      expect(unknown.inventoryIssueCode, 'missingStockUnit');

      await events.updateStatus(eventId, 'skipped');
      await stock.addTransaction(
        medicationId,
        transactionType: 'initial_stock',
        quantity: '10',
        quantityUnit: 'capsule',
      );
      final mismatch = await events.updateStatus(eventId, 'taken');
      expect(mismatch.status, 'taken');
      expect(mismatch.inventoryIssueCode, 'doseUnitConflict');
      expect((await stock.get(medicationId)).currentQuantity, '10');
    },
  );

  test('concurrent repeated Taken requests create one deduction', () async {
    await recordStock('10');
    final results = await Future.wait([
      events.updateStatus(eventId, 'taken'),
      events.updateStatus(eventId, 'taken'),
    ]);
    expect(results.map((item) => item.status), ['taken', 'taken']);
    expect((await stock.get(medicationId)).currentQuantity, '8.75');
    expect(
      (await stock.transactions(medicationId))
          .where((item) => item.transactionType == 'dose_deduction'),
      hasLength(1),
    );
  });

  test('dose status and stock ledger persist after database reopen', () async {
    await recordStock('10');
    await events.updateStatus(eventId, 'taken');
    await database.close();
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    stock = StockRepository(
      Future.value(database),
      clock: () => DateTime.utc(2026, 1, 5, 9),
    );
    events = DoseEventRepository(
      Future.value(database),
      stockRepository: stock,
      clock: () => DateTime.utc(2026, 1, 5, 9),
    );
    expect((await events.get(eventId)).status, 'taken');
    expect((await stock.get(medicationId)).currentQuantity, '8.75');
    expect(await stock.transactions(medicationId), hasLength(2));
  });
}
