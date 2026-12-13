import '../../features/home/data/dose_event_repository.dart';
import '../../features/medications/data/medication_repository.dart';
import '../../features/medications/data/schedule_repository.dart';
import '../../features/medications/data/stock_repository.dart';
import '../../features/profile/data/profile_repository.dart';
import '../../features/reminders/data/profile_time.dart' as profile_time;
import 'app_database.dart';

/// Enables demo data seeding for local/demo builds:
/// `--dart-define=MEDIMATE_SEED_DEMO=true`.
const seedDemoDataOnLaunch = bool.fromEnvironment('MEDIMATE_SEED_DEMO');

/// Timezone used for the demo profile. Override with
/// `--dart-define=MEDIMATE_DEMO_TIMEZONE=Region/City`.
const demoTimezone = String.fromEnvironment(
  'MEDIMATE_DEMO_TIMEZONE',
  defaultValue: 'Asia/Kolkata',
);

const _allDays = [
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
];

class _DemoSchedule {
  const _DemoSchedule(this.time, this.quantity, this.unit, [this.days]);

  final String time;
  final String quantity;
  final String unit;
  final List<String>? days;
}

class _DemoMedication {
  const _DemoMedication({
    required this.values,
    this.schedules = const [],
    this.stockUnit,
    this.initialStock,
    this.lowStockThreshold,
  });

  final Map<String, dynamic> values;
  final List<_DemoSchedule> schedules;
  final String? stockUnit;
  final String? initialStock;
  final String? lowStockThreshold;
}

/// Populates an empty local database with a realistic, fictional patient
/// record: profile, allergies, conditions, medications, schedules, stock and
/// two weeks of dose history. All writes go through the app repositories so
/// the same validation and ledger rules apply as for user-entered data.
class DemoDataSeeder {
  DemoDataSeeder(
    this._database, {
    this.timezone = demoTimezone,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Future<AppDatabase> _database;
  final String timezone;
  final DateTime Function() _clock;

  static const historyDays = 14;

  /// Seeds only when there is no profile and no medication. Returns whether
  /// data was written.
  Future<bool> seedIfEmpty() async {
    final db = await (await _database).database;
    final profiles = await db.rawQuery('SELECT COUNT(*) AS n FROM profile');
    final medications = await db.rawQuery(
      'SELECT COUNT(*) AS n FROM medications',
    );
    if ((profiles.single['n']! as int) > 0 ||
        (medications.single['n']! as int) > 0) {
      return false;
    }
    await _seed();
    return true;
  }

  Future<void> _seed() async {
    final now = _clock();
    final today = profile_time.currentDateInTimezone(timezone, now: now);
    final historyStart = today.subtract(const Duration(days: historyDays - 1));

    final profiles = ProfileRepository(_database);
    await profiles.saveProfile(
      fullName: 'Arjun Mehta',
      dateOfBirth: '1968-03-22',
      sex: 'Male',
      timezone: timezone,
    );
    await profiles.saveAllergy(
      name: 'Penicillin',
      reaction: 'Hives and facial swelling',
      severity: 'severe',
      notes: 'Reaction to amoxicillin in 2009. Avoid all penicillins.',
    );
    await profiles.saveAllergy(
      name: 'Sulfonamide antibiotics',
      reaction: 'Widespread itchy rash',
      severity: 'moderate',
    );
    await profiles.saveAllergy(
      name: 'Shellfish',
      reaction: 'Lip tingling',
      severity: 'mild',
    );
    await profiles.saveCondition(
      name: 'Type 2 diabetes mellitus',
      diagnosedDate: '2016-08-10',
      notes: 'HbA1c 7.1% at last review. Follows up every 3 months.',
    );
    await profiles.saveCondition(
      name: 'Essential hypertension',
      diagnosedDate: '2018-02-14',
      notes: 'Home BP readings usually 130/85.',
    );
    await profiles.saveCondition(
      name: 'Hypothyroidism',
      diagnosedDate: '2020-11-03',
    );
    await profiles.saveCondition(
      name: 'Hyperlipidemia',
      diagnosedDate: '2021-06-21',
    );

    final medications = MedicationRepository(_database);
    final schedules = ScheduleRepository(_database, clock: _clock);
    final stock = StockRepository(
      _database,
      clock: () => now.subtract(const Duration(days: historyDays)),
    );

    final scheduleStart = _dateText(
      historyStart.subtract(const Duration(days: 30)),
    );
    final completedEnd = today.subtract(const Duration(days: 40));
    final completedStart = completedEnd.subtract(const Duration(days: 4));

    final demo = <_DemoMedication>[
      _DemoMedication(
        values: {
          'medicine_name': 'Glycomet 500',
          'generic_name': 'Metformin hydrochloride',
          'active_ingredients': [
            {'name': 'Metformin hydrochloride', 'strength': '500 mg'},
          ],
          'strength': '500 mg',
          'dosage': '1',
          'dosage_unit': 'tablet',
          'dosage_form': 'Tablet',
          'route': 'oral',
          'frequency': 'Twice daily',
          'instructions': 'Take with or right after breakfast and dinner.',
          'start_date': '2016-08-12',
        },
        schedules: const [
          _DemoSchedule('08:30', '1', 'tablet'),
          _DemoSchedule('20:30', '1', 'tablet'),
        ],
        stockUnit: 'tablet',
        initialStock: '60',
        lowStockThreshold: '14',
      ),
      _DemoMedication(
        values: {
          'medicine_name': 'Amlong 5',
          'generic_name': 'Amlodipine',
          'active_ingredients': [
            {'name': 'Amlodipine besylate', 'strength': '5 mg'},
          ],
          'strength': '5 mg',
          'dosage': '1',
          'dosage_unit': 'tablet',
          'dosage_form': 'Tablet',
          'route': 'oral',
          'frequency': 'Once daily',
          'instructions': 'Take in the morning, with or without food.',
          'start_date': '2018-02-20',
        },
        schedules: const [_DemoSchedule('09:00', '1', 'tablet')],
        stockUnit: 'tablet',
        initialStock: '30',
        lowStockThreshold: '7',
      ),
      _DemoMedication(
        values: {
          'medicine_name': 'Atorva 10',
          'generic_name': 'Atorvastatin',
          'active_ingredients': [
            {'name': 'Atorvastatin calcium', 'strength': '10 mg'},
          ],
          'strength': '10 mg',
          'dosage': '1',
          'dosage_unit': 'tablet',
          'dosage_form': 'Tablet',
          'route': 'oral',
          'frequency': 'Once daily at bedtime',
          'instructions': 'Take at night. Avoid large amounts of grapefruit.',
          'start_date': '2021-06-25',
        },
        schedules: const [_DemoSchedule('21:30', '1', 'tablet')],
        stockUnit: 'tablet',
        initialStock: '16',
        lowStockThreshold: '7',
      ),
      _DemoMedication(
        values: {
          'medicine_name': 'Thyronorm 50',
          'generic_name': 'Levothyroxine sodium',
          'active_ingredients': [
            {'name': 'Levothyroxine sodium', 'strength': '50 mcg'},
          ],
          'strength': '50 mcg',
          'dosage': '1',
          'dosage_unit': 'tablet',
          'dosage_form': 'Tablet',
          'route': 'oral',
          'frequency': 'Once daily, empty stomach',
          'instructions':
              'Take with water 30-60 minutes before breakfast. '
              'Keep 4 hours apart from calcium or iron supplements.',
          'start_date': '2020-11-05',
        },
        schedules: const [_DemoSchedule('06:30', '1', 'tablet')],
        stockUnit: 'tablet',
        initialStock: '100',
        lowStockThreshold: '15',
      ),
      _DemoMedication(
        values: {
          'medicine_name': 'Uprise-D3 60K',
          'generic_name': 'Cholecalciferol',
          'active_ingredients': [
            {'name': 'Cholecalciferol (vitamin D3)', 'strength': '60000 IU'},
          ],
          'strength': '60000 IU',
          'dosage': '1',
          'dosage_unit': 'capsule',
          'dosage_form': 'Soft gelatin capsule',
          'route': 'oral',
          'frequency': 'Once weekly (Sunday)',
          'instructions': 'Take after a meal on Sundays.',
          'start_date': _dateText(
            historyStart.subtract(const Duration(days: 30)),
          ),
        },
        schedules: const [
          _DemoSchedule('10:00', '1', 'capsule', ['sunday']),
        ],
        stockUnit: 'capsule',
        initialStock: '8',
        lowStockThreshold: '2',
      ),
      _DemoMedication(
        values: {
          'medicine_name': 'Dolo 650',
          'generic_name': 'Paracetamol',
          'active_ingredients': [
            {'name': 'Paracetamol', 'strength': '650 mg'},
          ],
          'strength': '650 mg',
          'dosage': '1',
          'dosage_unit': 'tablet',
          'dosage_form': 'Tablet',
          'route': 'oral',
          'frequency': 'As needed for fever or pain',
          'instructions': 'At least 6 hours between doses. No more than 4 tablets in 24 hours.',
          'status': 'paused',
        },
        stockUnit: 'tablet',
        initialStock: '15',
        lowStockThreshold: '5',
      ),
      _DemoMedication(
        values: {
          'medicine_name': 'Azithral 500',
          'generic_name': 'Azithromycin',
          'active_ingredients': [
            {'name': 'Azithromycin', 'strength': '500 mg'},
          ],
          'strength': '500 mg',
          'dosage': '1',
          'dosage_unit': 'tablet',
          'dosage_form': 'Tablet',
          'route': 'oral',
          'frequency': 'Once daily for 5 days',
          'instructions': 'Course for a chest infection. Completed.',
          'start_date': _dateText(completedStart),
          'end_date': _dateText(completedEnd),
          'status': 'completed',
        },
      ),
    ];

    for (final item in demo) {
      final medication = await medications.create(item.values);
      if (item.stockUnit != null) {
        await stock.updateSettings(
          medication.id,
          quantityUnit: item.stockUnit!,
          lowStockThreshold: item.lowStockThreshold,
        );
        await stock.addTransaction(
          medication.id,
          transactionType: 'initial_stock',
          quantity: item.initialStock!,
          quantityUnit: item.stockUnit!,
          reason: 'Pharmacy purchase',
        );
      }
      for (final schedule in item.schedules) {
        await schedules.create(medication.id, {
          'scheduled_time': schedule.time,
          'dose_quantity': schedule.quantity,
          'dose_unit': schedule.unit,
          'recurrence_days': schedule.days ?? _allDays,
          'start_date': scheduleStart,
          'end_date': null,
          'is_active': true,
        });
      }
    }

    // Generate dose events for the history window plus today, then record a
    // plausible adherence pattern for the doses whose time has passed.
    final doses = DoseEventRepository(_database, clock: _clock);
    await doses.generateWithConflicts(startDate: historyStart, endDate: today);
    final events = await doses.list(startDate: historyStart, endDate: today);
    final nowUtc = now.toUtc();
    final past =
        events.where((event) => event.scheduledAt.isBefore(nowUtc)).toList()
          ..sort((a, b) => a.scheduledAt.compareTo(b.scheduledAt));
    for (var index = 0; index < past.length; index++) {
      final event = past[index];
      final isToday =
          nowUtc.difference(event.scheduledAt) < const Duration(hours: 12);
      final String status;
      if (!isToday && index % 17 == 5) {
        status = 'missed';
      } else if (!isToday && index % 23 == 11) {
        status = 'skipped';
      } else {
        status = 'taken';
      }
      final takenAt = event.scheduledAt.add(Duration(minutes: 3 + index % 25));
      await doses.updateStatus(
        event.id,
        status,
        actualTakenAt: status == 'taken'
            ? (takenAt.isAfter(nowUtc) ? nowUtc : takenAt)
            : null,
      );
    }
  }

  static String _dateText(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';
}
