import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';
import 'package:medimate_ai/core/database/app_database.dart';
import 'package:medimate_ai/core/theme/app_theme.dart';
import 'package:medimate_ai/features/home/data/dose_event.dart';
import 'package:medimate_ai/features/home/data/dose_event_providers.dart';
import 'package:medimate_ai/features/home/data/dose_event_repository.dart';
import 'package:medimate_ai/features/medications/data/medication.dart';
import 'package:medimate_ai/features/medications/data/medication_management_models.dart';
import 'package:medimate_ai/features/medications/data/medication_repository.dart';
import 'package:medimate_ai/features/medications/data/schedule_recurrence_service.dart';
import 'package:medimate_ai/features/medications/data/schedule_repository.dart';
import 'package:medimate_ai/features/medications/data/stock_repository.dart';
import 'package:medimate_ai/features/medications/presentation/medication_detail_screen.dart';
import 'package:medimate_ai/features/medications/presentation/schedule_form_screen.dart';
import 'package:medimate_ai/features/medications/providers.dart';
import 'package:medimate_ai/features/profile/providers.dart';
import 'package:medimate_ai/features/reminders/presentation/reminders_screen.dart';

import 'support/fixture_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('schedule form validates and creates a local schedule', (
    tester,
  ) async {
    _setMobileSize(tester);
    final schedules = _MemoryScheduleRepository();
    final adapter = FixtureAdapter({});
    final dio = fixtureDio({})..httpClientAdapter = adapter;
    await _pumpScheduleForm(tester, schedules, adapter, dio);

    await tester.scrollUntilVisible(
      find.byKey(const Key('save-schedule')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('save-schedule')));
    await tester.pumpAndSettle();
    expect(find.text('Enter a dose amount greater than zero'), findsOneWidget);
    expect(find.text('Enter a dose unit'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.byKey(const Key('schedule-dose-quantity')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byKey(const Key('schedule-dose-quantity')),
      '1.25',
    );
    await tester.enterText(
      find.byKey(const Key('schedule-dose-unit')),
      'tablet',
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('weekday-monday')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('weekday-monday')));
    await tester.scrollUntilVisible(
      find.byKey(const Key('schedule-time')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('schedule-time')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('save-schedule')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('save-schedule')));
    await tester.pumpAndSettle();

    expect(schedules.items, hasLength(1));
    expect(schedules.items.single.medicationId, 1);
    expect(schedules.items.single.doseQuantity, '1.25');
    expect(schedules.items.single.doseUnit, 'tablet');
    expect(schedules.items.single.recurrenceDays, ['monday']);
    expect(schedules.items.single.isActive, isTrue);
    expect(adapter.requests, isEmpty);
    _resetMobileSize(tester);
    dio.close(force: true);
  });

  testWidgets('editing a schedule saves fields and activation locally', (
    tester,
  ) async {
    _setMobileSize(tester);
    final schedules = _MemoryScheduleRepository()
      ..items.add(_schedule(isActive: true));
    final adapter = FixtureAdapter({});
    final dio = fixtureDio({})..httpClientAdapter = adapter;
    await _pumpScheduleForm(
      tester,
      schedules,
      adapter,
      dio,
      schedule: schedules.items.single,
    );

    await tester.scrollUntilVisible(
      find.byType(SwitchListTile),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byType(SwitchListTile));
    await tester.scrollUntilVisible(
      find.byKey(const Key('save-schedule')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('save-schedule')));
    await tester.pumpAndSettle();

    expect(schedules.items.single.isActive, isFalse);
    expect(schedules.updateCalls, 1);
    expect(schedules.statusCalls, 1);
    expect(adapter.requests, isEmpty);
    _resetMobileSize(tester);
    dio.close(force: true);
  });

  testWidgets('medication details show schedules and disable them locally', (
    tester,
  ) async {
    _setMobileSize(tester);
    final schedules = _MemoryScheduleRepository()
      ..items.add(_schedule(isActive: true));
    final adapter = FixtureAdapter({});
    final dio = fixtureDio({})..httpClientAdapter = adapter;
    final router = GoRouter(
      initialLocation: '/medicines/1',
      routes: [
        GoRoute(
          path: '/medicines/:medicationId',
          builder: (context, state) =>
              const MedicationDetailScreen(medicationId: 1),
        ),
      ],
    );
    addTearDown(() {
      router.dispose();
      dio.close(force: true);
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          medicationRepositoryProvider.overrideWithValue(
            _MemoryMedicationRepository(),
          ),
          scheduleRepositoryProvider.overrideWithValue(schedules),
          doseEventRepositoryProvider.overrideWithValue(
            _MemoryDoseEventRepository(),
          ),
          stockRepositoryProvider.overrideWithValue(_MemoryStockRepository()),
          medicationDetailsProvider.overrideWith((ref, medicationId) async {
            final medication = await ref
                .watch(medicationRepositoryProvider)
                .get(medicationId);
            final stockRepository = ref.watch(stockRepositoryProvider);
            return MedicationDetails(
              medication: medication,
              schedules: await ref
                  .watch(scheduleRepositoryProvider)
                  .forMedication(medicationId),
              doseEvents: await ref
                  .watch(doseEventRepositoryProvider)
                  .history(medicationId: medicationId),
              stock: await stockRepository.get(medicationId),
              stockTransactions: await stockRepository.transactions(
                medicationId,
              ),
              identity: MedicationIdentityResult.notAttempted(medication.name),
              relatedFeaturesAvailable: true,
            );
          }),
        ],
        child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Schedule'), findsOneWidget);
    expect(find.textContaining('1 tablet'), findsOneWidget);
    await tester.tap(find.byTooltip('Deactivate schedule'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();

    expect(schedules.items.single.isActive, isFalse);
    expect(adapter.requests, isEmpty);
    _resetMobileSize(tester);
  });

  testWidgets('today generation uses local schedule data without HTTP', (
    tester,
  ) async {
    _setMobileSize(tester);
    final events = _MemoryDoseEventRepository();
    final adapter = FixtureAdapter({});
    final dio = fixtureDio({})..httpClientAdapter = adapter;
    addTearDown(() => dio.close(force: true));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          doseEventRepositoryProvider.overrideWithValue(events),
          profileTimezoneProvider.overrideWith((ref) async => 'UTC'),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const RemindersScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('generate-today-doses')));
    await tester.pumpAndSettle();
    expect(events.generateCalls, 1);
    expect(find.text('Dose test medicine'), findsOneWidget);
    expect(find.text('Select a dose to record its status.'), findsOneWidget);
    expect(adapter.requests, isEmpty);
    _resetMobileSize(tester);
  });
}

Future<void> _pumpScheduleForm(
  WidgetTester tester,
  _MemoryScheduleRepository schedules,
  FixtureAdapter adapter,
  Dio dio, {
  MedicationSchedule? schedule,
}) async {
  final router = GoRouter(
    initialLocation: schedule == null
        ? '/medicines/1/schedules/new'
        : '/medicines/1/schedules/${schedule.id}/edit',
    routes: [
      GoRoute(
        path: '/medicines/:medicationId/schedules/new',
        builder: (context, state) => ScheduleFormScreen(medicationId: 1),
      ),
      GoRoute(
        path: '/medicines/:medicationId/schedules/:scheduleId/edit',
        builder: (context, state) =>
            ScheduleFormScreen(medicationId: 1, schedule: schedule),
      ),
    ],
  );
  addTearDown(() {
    router.dispose();
    dio.close(force: true);
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        medicationRepositoryProvider.overrideWithValue(
          _MemoryMedicationRepository(),
        ),
        scheduleRepositoryProvider.overrideWithValue(schedules),
        medicationProvider(1).overrideWith(
          (ref) async => const Medication(
            id: 1,
            name: 'Dose test medicine',
            status: 'active',
          ),
        ),
        profileTimezoneProvider.overrideWith((ref) async => 'UTC'),
      ],
      child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

class _MemoryScheduleRepository implements ScheduleRepository {
  final List<MedicationSchedule> items = [];
  int _nextId = 1;
  int updateCalls = 0;
  int statusCalls = 0;

  @override
  ScheduleRecurrenceService get recurrence => const ScheduleRecurrenceService();

  @override
  Future<int> createInTransaction(
    Transaction transaction,
    int medicationId,
    Map<String, dynamic> values,
  ) => throw UnimplementedError();

  @override
  Future<MedicationSchedule> create(
    int medicationId,
    Map<String, dynamic> values,
  ) async {
    final schedule = _schedule(
      id: _nextId++,
      medicationId: medicationId,
      time: values['scheduled_time'] as String,
      quantity: values['dose_quantity'] as String,
      unit: values['dose_unit'] as String,
      days: List<String>.from(values['recurrence_days'] as List),
      startDate: values['start_date'] as String,
      endDate: values['end_date'] as String?,
      isActive: values['is_active'] as bool? ?? true,
    );
    items.add(schedule);
    return schedule;
  }

  @override
  Future<MedicationSchedule> update(
    int scheduleId,
    Map<String, dynamic> values,
  ) async {
    updateCalls++;
    final current = await get(scheduleId);
    final updated = _schedule(
      id: scheduleId,
      medicationId: current.medicationId,
      time: values['scheduled_time'] as String,
      quantity: values['dose_quantity'] as String,
      unit: values['dose_unit'] as String,
      days: List<String>.from(values['recurrence_days'] as List),
      startDate: values['start_date'] as String,
      endDate: values['end_date'] as String?,
      isActive: current.isActive,
    );
    items[items.indexWhere((item) => item.id == scheduleId)] = updated;
    return updated;
  }

  @override
  Future<MedicationSchedule> setActive(int scheduleId, bool isActive) async {
    statusCalls++;
    final current = await get(scheduleId);
    final updated = _schedule(
      id: current.id,
      medicationId: current.medicationId,
      time: current.scheduledTime,
      quantity: current.doseQuantity,
      unit: current.doseUnit,
      days: current.recurrenceDays,
      startDate: _dateText(current.startDate),
      endDate: current.endDate == null ? null : _dateText(current.endDate!),
      isActive: isActive,
    );
    items[items.indexWhere((item) => item.id == scheduleId)] = updated;
    return updated;
  }

  @override
  Future<void> delete(int scheduleId) async {
    items.removeWhere((item) => item.id == scheduleId);
  }

  @override
  Future<MedicationSchedule> get(int scheduleId) async =>
      items.singleWhere((item) => item.id == scheduleId);

  @override
  Future<List<MedicationSchedule>> list() async => List.of(items);

  @override
  Future<List<MedicationSchedule>> forMedication(int medicationId) async =>
      items.where((item) => item.medicationId == medicationId).toList();
}

class _MemoryMedicationRepository implements MedicationRepository {
  static const _medication = Medication(
    id: 1,
    name: 'Dose test medicine',
    status: 'active',
  );

  @override
  Future<Medication> get(int medicationId) async => _medication;

  @override
  Future<List<Medication>> list({String? status, String? search}) async =>
      const [_medication];

  @override
  Future<Medication> create(Map<String, dynamic> values) async => _medication;

  @override
  Future<int> createInTransaction(
    Transaction transaction,
    Map<String, dynamic> values,
  ) => throw UnimplementedError();

  @override
  Future<Medication> update(
    int medicationId,
    Map<String, dynamic> values,
  ) async => _medication;

  @override
  Future<Medication> changeStatus(int medicationId, String status) async =>
      _medication;

  @override
  Future<void> delete(int medicationId) async {}

  @override
  Future<MedicationDetails> details(int medicationId) async =>
      MedicationDetails(
        medication: _medication,
        schedules: const [],
        doseEvents: const [],
        stock: const MedicationStock(
          medicationId: 1,
          medicineName: 'Dose test medicine',
          stockStatus: 'unavailable',
        ),
        stockTransactions: const [],
        identity: MedicationIdentityResult.notAttempted('Dose test medicine'),
      );
}

class _MemoryDoseEventRepository implements DoseEventRepository {
  final List<DoseEvent> items = [];
  int generateCalls = 0;
  int statusCalls = 0;

  @override
  ScheduleRecurrenceService get recurrence => const ScheduleRecurrenceService();

  @override
  StockRepository get stockRepository => throw UnimplementedError();

  @override
  Future<DoseEvent> updateStatus(
    int eventId,
    String status, {
    DateTime? actualTakenAt,
  }) async {
    statusCalls++;
    final current = items.singleWhere((item) => item.id == eventId);
    final updated = DoseEvent(
      id: current.id,
      medicationId: current.medicationId,
      scheduleId: current.scheduleId,
      medicationName: current.medicationName,
      scheduledAt: current.scheduledAt,
      scheduledTime: current.scheduledTime,
      timezone: current.timezone,
      quantity: current.quantity,
      unit: current.unit,
      status: status,
      actualTakenAt: status == 'taken'
          ? actualTakenAt ?? current.actualTakenAt ?? DateTime.utc(2026, 1, 5)
          : null,
      notes: current.notes,
      createdAt: current.createdAt,
      updatedAt: DateTime.utc(2026, 1, 5),
    );
    items[items.indexWhere((item) => item.id == eventId)] = updated;
    return updated;
  }

  @override
  Future<int> generate({
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    generateCalls++;
    if (items.isEmpty) {
      items.add(
        DoseEvent(
          id: 1,
          medicationId: 1,
          scheduleId: 1,
          medicationName: 'Dose test medicine',
          scheduledAt: DateTime.utc(
            startDate.year,
            startDate.month,
            startDate.day,
            8,
            30,
          ),
          scheduledTime: '08:30:00',
          timezone: 'UTC',
          quantity: '1',
          unit: 'tablet',
          status: 'scheduled',
        ),
      );
      return 1;
    }
    return 0;
  }

  @override
  Future<DoseGenerationResult> generateWithConflicts({
    required DateTime startDate,
    required DateTime endDate,
  }) async => DoseGenerationResult(
    createdCount: await generate(startDate: startDate, endDate: endDate),
    conflicts: const [],
  );

  @override
  Future<List<DoseEvent>> today() async => List.of(items);

  @override
  Future<DoseEvent> get(int eventId) async =>
      items.singleWhere((item) => item.id == eventId);

  @override
  Future<List<DoseEvent>> list({
    DateTime? onDate,
    DateTime? startDate,
    DateTime? endDate,
    String? status,
    int? medicationId,
  }) async => List.of(items);

  @override
  Future<List<DoseEvent>> history({
    required int medicationId,
    DateTime? startDate,
    DateTime? endDate,
    String? status,
  }) async => List.of(items);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemoryStockRepository extends StockRepository {
  _MemoryStockRepository() : super(Completer<AppDatabase>().future);

  @override
  Future<MedicationStock> get(int medicationId) async => const MedicationStock(
    medicationId: 1,
    medicineName: 'Dose test medicine',
    stockStatus: 'unknown',
  );

  @override
  Future<List<MedicationStockTransaction>> transactions(
    int medicationId,
  ) async => const [];
}

MedicationSchedule _schedule({
  int id = 1,
  int medicationId = 1,
  String time = '08:30:00',
  String quantity = '1',
  String unit = 'tablet',
  List<String> days = const ['monday'],
  String startDate = '2026-01-05',
  String? endDate,
  bool isActive = true,
}) => MedicationSchedule(
  id: id,
  medicationId: medicationId,
  scheduledTime: time,
  doseQuantity: quantity,
  doseUnit: unit,
  recurrenceDays: days,
  startDate: DateTime.parse(startDate),
  endDate: endDate == null ? null : DateTime.parse(endDate),
  isActive: isActive,
);

String _dateText(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

void _setMobileSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
}

void _resetMobileSize(WidgetTester tester) {
  tester.view.resetPhysicalSize();
  tester.view.resetDevicePixelRatio();
}
