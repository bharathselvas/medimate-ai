import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:medimate_ai/core/database/app_database.dart';
import 'package:medimate_ai/features/assistant/data/personal_context.dart';
import 'package:medimate_ai/features/assistant/data/personal_context_service.dart';
import 'package:medimate_ai/features/home/data/dose_event_repository.dart';
import 'package:medimate_ai/features/medications/data/medication_repository.dart';
import 'package:medimate_ai/features/medications/data/schedule_repository.dart';
import 'package:medimate_ai/features/medications/data/stock_repository.dart';
import 'package:medimate_ai/features/profile/data/profile_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory directory;
  late AppDatabase database;
  late ProfileRepository profile;
  late MedicationRepository medications;
  late ScheduleRepository schedules;
  late StockRepository stock;
  late DoseEventRepository doses;
  late PersonalContextService context;

  final now = DateTime.utc(2026, 1, 5, 7);

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'medimate-personal-context-',
    );
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}/context.sqlite',
    );
    profile = ProfileRepository(Future.value(database));
    medications = MedicationRepository(Future.value(database));
    schedules = ScheduleRepository(Future.value(database));
    stock = StockRepository(Future.value(database), clock: () => now);
    doses = DoseEventRepository(
      Future.value(database),
      stockRepository: stock,
      clock: () => now,
    );
    context = PersonalContextService(
      profile: profile,
      medications: medications,
      schedules: schedules,
      doses: doses,
      clock: () => now,
    );
    await profile.saveProfile(timezone: 'UTC');
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  test('question classifier selects only directly relevant categories', () {
    expect(
      PersonalContextSelection.forQuestion('What medicines am I taking?')
          .categories,
      {PersonalContextKind.medications},
    );
    expect(
      PersonalContextSelection.forQuestion('What allergies do I have?')
          .categories,
      {PersonalContextKind.allergies},
    );
    expect(
      PersonalContextSelection.forQuestion('What conditions do I have?')
          .categories,
      {PersonalContextKind.conditions},
    );
    expect(
      PersonalContextSelection.forQuestion('What did I take today?').categories,
      {PersonalContextKind.todayDoses},
    );
    expect(
      PersonalContextSelection.forQuestion('What is my next dose?').categories,
      {PersonalContextKind.schedules, PersonalContextKind.upcomingDoses},
    );
    expect(
      PersonalContextSelection.forQuestion('Show my medication history')
          .categories,
      {PersonalContextKind.medications, PersonalContextKind.doseHistory},
    );
    expect(
      PersonalContextSelection.forQuestion('What is a common side effect?')
          .isEmpty,
      isTrue,
    );
    expect(
      PersonalContextSelection.forQuestion(
        'I cannot breathe; what medicines do I take?',
      ).isEmpty,
      isTrue,
    );
  });

  test('current medication context excludes paused, discontinued and out-of-date records', () async {
    await medications.create({
      'medicine_name': 'Current medicine',
      'generic_name': 'current generic',
      'strength': '10 mg',
      'dosage_form': 'tablet',
      'route': 'oral',
      'instructions': 'Take with food',
      'start_date': '2026-01-05',
      'end_date': '2026-01-05',
    });
    await medications.create({
      'medicine_name': 'Paused medicine',
      'status': 'paused',
    });
    await medications.create({
      'medicine_name': 'Discontinued medicine',
      'status': 'discontinued',
    });
    await medications.create({
      'medicine_name': 'Future medicine',
      'start_date': '2026-01-06',
    });
    await medications.create({
      'medicine_name': 'Expired medicine',
      'end_date': '2026-01-04',
    });

    final snapshot = await context.prepare(
      PersonalContextSelection.forQuestion('What medicines am I taking?'),
      sharingAllowed: true,
    );

    expect(snapshot.sections, hasLength(1));
    expect(snapshot.sections.single.status, PersonalContextStatus.available);
    final record = snapshot.sections.single.records.single;
    expect(record['name'], 'Current medicine');
    expect(record['genericName'], 'current generic');
    expect(record['instructions'], 'Take with food');
    expect(record['startDate'], '2026-01-05');
    expect(record['endDate'], '2026-01-05');
  });

  test(
    'allergies and conditions distinguish empty records from load failures',
    () async {
      final empty = await context.prepare(
        PersonalContextSelection.forQuestion('What allergies do I have?'),
        sharingAllowed: true,
      );
      expect(empty.sections.single.status, PersonalContextStatus.empty);

      await profile.saveAllergy(
        name: 'Peanuts',
        reaction: 'Hives',
        severity: 'moderate',
        notes: 'Unrelated private note',
      );
      await profile.saveCondition(name: 'Asthma', diagnosedDate: '2020-03-01');

      final allergies = await context.prepare(
        PersonalContextSelection.forQuestion('What allergies do I have?'),
        sharingAllowed: true,
      );
      expect(allergies.sections, hasLength(1));
      expect(allergies.sections.single.kind, PersonalContextKind.allergies);
      expect(allergies.sections.single.records.single, {
        'name': 'Peanuts',
        'reaction': 'Hives',
        'severity': 'moderate',
      });
      expect(
        allergies.toPromptJson(),
        isNot(contains('Unrelated private note')),
      );

      final conditions = await context.prepare(
        PersonalContextSelection.forQuestion('What conditions do I have?'),
        sharingAllowed: true,
      );
      expect(conditions.sections.single.records.single, {
        'name': 'Asthma',
        'diagnosedDate': '2020-03-01',
      });

      final db = await database.database;
      await db.execute('DROP TABLE allergies');
      final unavailable = await context.prepare(
        PersonalContextSelection.forQuestion('What allergies do I have?'),
        sharingAllowed: true,
      );
      expect(
        unavailable.sections.single.status,
        PersonalContextStatus.unavailable,
      );
    },
  );

  test(
    'dose questions use current local schedule and recorded dose history',
    () async {
      final medicationId = (await medications.create({
        'medicine_name': 'Scheduled medicine',
      })).id;
      await schedules.create(medicationId, {
        'scheduled_time': '08:00:00',
        'dose_quantity': '1',
        'dose_unit': 'tablet',
        'recurrence_days': ['monday'],
        'start_date': '2026-01-05',
      });
      await stock.addTransaction(
        medicationId,
        transactionType: 'initial_stock',
        quantity: '5',
        quantityUnit: 'tablet',
      );
      await doses.generate(
        startDate: DateTime.utc(2026, 1, 5),
        endDate: DateTime.utc(2026, 1, 5),
      );
      final event = (await doses.today()).single;
      await doses.updateStatus(event.id, 'taken');

      final today = await context.prepare(
        PersonalContextSelection.forQuestion('What did I take today?'),
        sharingAllowed: true,
      );
      expect(today.sections, hasLength(1));
      expect(today.sections.single.kind, PersonalContextKind.todayDoses);
      expect(
        today.sections.single.records.single['medication'],
        'Scheduled medicine',
      );
      expect(today.sections.single.records.single['status'], 'taken');

      final nextDose = await context.prepare(
        PersonalContextSelection.forQuestion('What is my next dose?'),
        sharingAllowed: true,
      );
      final upcomingSection = nextDose.sections.singleWhere(
        (section) => section.kind == PersonalContextKind.upcomingDoses,
      );
      expect(upcomingSection.status, PersonalContextStatus.available);
      expect(
        upcomingSection.records.first['scheduledAt'],
        startsWith('2026-01-12T08:00:00.000'),
      );

      final history = await context.prepare(
        PersonalContextSelection.forQuestion('Show my medication history'),
        sharingAllowed: true,
      );
      final historySection = history.sections.singleWhere(
        (section) => section.kind == PersonalContextKind.doseHistory,
      );
      expect(historySection.records.single['status'], 'taken');
    },
  );

  test('every request reloads changed and deleted local records', () async {
    final allergy = await profile.saveAllergy(name: 'Old name');
    final selection = PersonalContextSelection.forQuestion(
      'What allergies do I have?',
    );
    final before = await context.prepare(selection, sharingAllowed: true);
    expect(before.sections.single.records.single['name'], 'Old name');

    await profile.saveAllergy(id: allergy.id, name: 'Updated name');
    final updated = await context.prepare(selection, sharingAllowed: true);
    expect(updated.sections.single.records.single['name'], 'Updated name');

    await profile.deleteAllergy(allergy.id);
    final deleted = await context.prepare(selection, sharingAllowed: true);
    expect(deleted.sections.single.status, PersonalContextStatus.empty);
  });
}
