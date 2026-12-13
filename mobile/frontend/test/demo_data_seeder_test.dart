import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:medimate_ai/core/database/app_database.dart';
import 'package:medimate_ai/core/database/demo_data_seeder.dart';
import 'package:medimate_ai/features/home/data/dose_event_repository.dart';
import 'package:medimate_ai/features/medications/data/medication_repository.dart';
import 'package:medimate_ai/features/medications/data/stock_repository.dart';
import 'package:medimate_ai/features/profile/data/profile_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory directory;
  late AppDatabase database;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('medimate-seed-');
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}/seed.sqlite',
    );
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  test('seeds a complete demo record once', () async {
    final now = DateTime.utc(2026, 12, 12, 9, 30); // 15:00 in Kolkata
    final db = Future.value(database);
    final seeder = DemoDataSeeder(db, clock: () => now);

    expect(await seeder.seedIfEmpty(), isTrue);
    expect(await seeder.seedIfEmpty(), isFalse);

    final overview = await ProfileRepository(db).load();
    expect(overview.profile?.fullName, 'Arjun Mehta');
    expect(overview.allergies, hasLength(3));
    expect(overview.conditions, hasLength(4));

    final medications = await MedicationRepository(db).list();
    expect(medications, hasLength(7));
    expect(medications.where((m) => m.status == 'active'), hasLength(5));

    final doses = DoseEventRepository(db, clock: () => now);
    final events = await doses.list(
      startDate: DateTime(2026, 11, 29),
      endDate: DateTime(2026, 12, 12),
    );
    expect(events, isNotEmpty);
    expect(events.where((e) => e.status == 'taken'), isNotEmpty);
    expect(events.where((e) => e.status == 'missed'), isNotEmpty);
    expect(events.where((e) => e.inventoryIssueCode != null), isEmpty);
    // Evening doses later today stay scheduled.
    expect(
      events.where(
        (e) => e.status == 'scheduled' && e.scheduledAt.isAfter(now),
      ),
      isNotEmpty,
    );

    final low = await StockRepository(db, clock: () => now).lowStock();
    expect(low.map((s) => s.medicationId), isNotEmpty);
  });
}
