import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:medimate_ai/app.dart';
import 'package:medimate_ai/core/database/app_database.dart';
import 'package:medimate_ai/core/routing/app_router.dart';
import 'package:medimate_ai/features/home/data/dose_event.dart';
import 'package:medimate_ai/features/home/data/dose_event_repository.dart';
import 'package:medimate_ai/features/home/data/dose_event_providers.dart';
import 'package:medimate_ai/features/home/providers.dart';
import 'package:medimate_ai/features/medications/data/medication_repository.dart';
import 'package:medimate_ai/features/medications/data/schedule_repository.dart';
import 'package:medimate_ai/features/medications/data/stock_repository.dart';
import 'package:medimate_ai/features/profile/data/profile_repository.dart';
import 'package:medimate_ai/features/reminders/data/reminder_notifications.dart';
import 'package:medimate_ai/features/reminders/presentation/notification_dose_screen.dart';
import 'package:medimate_ai/features/reminders/providers.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fixture_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late AppDatabase database;
  late ProfileRepository profile;
  late MedicationRepository medications;
  late ScheduleRepository schedules;
  late DoseEventRepository doses;
  late StockRepository stock;
  late int medicationId;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('medimate-reminders-');
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}/reminders.sqlite',
    );
    final futureDatabase = Future.value(database);
    profile = ProfileRepository(futureDatabase);
    medications = MedicationRepository(futureDatabase);
    schedules = ScheduleRepository(futureDatabase, clock: () => now);
    doses = DoseEventRepository(futureDatabase, clock: () => now);
    stock = StockRepository(futureDatabase, clock: () => now);
    await profile.saveProfile(timezone: 'UTC');
    final medication = await medications.create({
      'medicine_name': 'Sample medicine',
    });
    medicationId = medication.id;
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  test('generates and schedules local events once without HTTP', () async {
    await _createSchedule(schedules, medicationId);
    final platform = _FakePlatform();
    final service = _service(
      profile: profile,
      medications: medications,
      schedules: schedules,
      doses: doses,
      platform: platform,
    );

    final result = await service.synchronize();
    final scheduledCalls = platform.scheduledCalls.length;
    final repeatedResult = await service.synchronize();

    expect(result.pendingCount, 30);
    expect(result.deferredCount, 0);
    expect(platform.pending, hasLength(30));
    expect(platform.scheduledCalls, hasLength(scheduledCalls));
    expect(repeatedResult.pendingCount, 30);
    expect(platform.scheduled.values.first.quantity, '1');
    expect(platform.bodies.values.first, contains('1 tablet'));
    expect(platform.bodies.values.first, contains('Sample medicine'));
  });

  test(
    'changed schedule replaces old notifications and cancels stale ones',
    () async {
      final scheduleId = await _createSchedule(schedules, medicationId);
      final platform = _FakePlatform();
      final service = _service(
        profile: profile,
        medications: medications,
        schedules: schedules,
        doses: doses,
        platform: platform,
      );
      await service.synchronize();
      final oldIds = platform.pending.keys.toSet();

      await schedules.update(scheduleId, _scheduleValues(time: '16:00:00'));
      await service.synchronize();

      expect(platform.pending.keys.toSet().intersection(oldIds), isEmpty);
      expect(platform.cancelled.toSet(), containsAll(oldIds));
      expect(platform.scheduled.values, isNotEmpty);
      expect(
        platform.scheduled.values.every(
          (event) => event.scheduledTime == '16:00:00',
        ),
        isTrue,
      );
    },
  );

  test(
    'changed dose details replace notifications using the stable event ID',
    () async {
      final scheduleId = await _createSchedule(schedules, medicationId);
      final platform = _FakePlatform();
      final service = _service(
        profile: profile,
        medications: medications,
        schedules: schedules,
        doses: doses,
        platform: platform,
      );
      await service.synchronize();
      final firstEventId = platform.scheduled.keys.first;
      final initialCallCount = platform.scheduledCalls.length;

      await schedules.update(
        scheduleId,
        _scheduleValues(time: '15:00:00', quantity: '2'),
      );
      await service.synchronize();

      expect(platform.pending, hasLength(30));
      expect(platform.scheduledCalls.length, initialCallCount + 30);
      expect(platform.scheduled[firstEventId]!.quantity, '2');
      expect(platform.bodies[firstEventId], contains('2 tablet'));
    },
  );

  test('taken, skipped, and missed doses have no pending reminders', () async {
    await _createSchedule(schedules, medicationId, time: '15:00:00');
    await _createSchedule(schedules, medicationId, time: '16:00:00');
    await _createSchedule(schedules, medicationId, time: '17:00:00');
    await stock.addTransaction(
      medicationId,
      transactionType: 'initial_stock',
      quantity: '100',
      quantityUnit: 'tablet',
    );
    final platform = _FakePlatform();
    final service = _service(
      profile: profile,
      medications: medications,
      schedules: schedules,
      doses: doses,
      platform: platform,
    );
    await service.synchronize();
    final todays = await doses.list(onDate: DateTime(2026, 12, 8));
    final eventsByTime = {
      for (final event in todays) event.scheduledTime: event,
    };

    final taken = await doses.updateStatus(
      eventsByTime['15:00:00']!.id,
      'taken',
    );
    final skipped = await doses.updateStatus(
      eventsByTime['16:00:00']!.id,
      'skipped',
    );
    final missed = await doses.updateStatus(
      eventsByTime['17:00:00']!.id,
      'missed',
    );
    await service.synchronize();

    expect(taken.actualTakenAt, isNotNull);
    expect(platform.pending.keys, isNot(contains(taken.id)));
    expect(platform.pending.keys, isNot(contains(skipped.id)));
    expect(platform.pending.keys, isNot(contains(missed.id)));
  });

  test(
    'discontinued medications have their pending reminders canceled',
    () async {
      await _createSchedule(schedules, medicationId);
      final platform = _FakePlatform();
      final service = _service(
        profile: profile,
        medications: medications,
        schedules: schedules,
        doses: doses,
        platform: platform,
      );
      await service.synchronize();
      final previousIds = platform.pending.keys.toSet();

      await medications.changeStatus(medicationId, 'discontinued');
      await service.synchronize();

      expect(platform.pending, isEmpty);
      expect(platform.cancelled.toSet(), containsAll(previousIds));
    },
  );

  test(
    'profile timezone changes regenerate reminders at local wall time',
    () async {
      await _createSchedule(schedules, medicationId, time: '15:00:00');
      final platform = _FakePlatform();
      final service = _service(
        profile: profile,
        medications: medications,
        schedules: schedules,
        doses: doses,
        platform: platform,
      );
      await service.synchronize();
      final utcInstants = platform.scheduled.values
          .map((event) => event.scheduledAt.toUtc())
          .toSet();

      await profile.saveProfile(timezone: 'America/New_York');
      await service.synchronize();

      final newUtcInstants = platform.scheduled.values
          .map((event) => event.scheduledAt.toUtc())
          .toSet();
      expect(newUtcInstants, isNot(utcInstants));
      expect(
        platform.scheduled.values.every(
          (event) => event.scheduledTime == '15:00:00',
        ),
        isTrue,
      );
    },
  );

  test('disabled schedule is canceled and no longer scheduled', () async {
    final scheduleId = await _createSchedule(schedules, medicationId);
    final platform = _FakePlatform();
    final service = _service(
      profile: profile,
      medications: medications,
      schedules: schedules,
      doses: doses,
      platform: platform,
    );
    await service.synchronize();
    final pendingBeforeDisable = platform.pending.keys.toSet();

    await schedules.setActive(scheduleId, false);
    await service.synchronize();

    expect(platform.pending, isEmpty);
    expect(platform.cancelled.toSet(), containsAll(pendingBeforeDisable));
  });

  test('private notification wording omits medication names', () async {
    await _createSchedule(schedules, medicationId);
    final platform = _FakePlatform();
    final service = _service(
      profile: profile,
      medications: medications,
      schedules: schedules,
      doses: doses,
      platform: platform,
      preferences: _FakePreferences(showMedicationNames: false),
    );

    await service.synchronize();

    expect(platform.bodies.values.first, isNot(contains('Sample medicine')));
    expect(platform.bodies.values.first, contains('scheduled dose'));
  });

  test('scheduling is capped below Android alarm limits', () async {
    for (var index = 0; index < 16; index++) {
      final hour = 13 + index ~/ 2;
      final minute = index.isEven ? '00' : '30';
      await _createSchedule(
        schedules,
        medicationId,
        time: '${hour.toString().padLeft(2, '0')}:$minute:00',
      );
    }
    final platform = _FakePlatform();
    final service = _service(
      profile: profile,
      medications: medications,
      schedules: schedules,
      doses: doses,
      platform: platform,
    );

    final result = await service.synchronize();

    expect(result.pendingCount, 450);
    expect(result.deferredCount, 30);
    expect(platform.pending, hasLength(450));
  });

  test(
    'permission denial leaves notifications unscheduled and reports state',
    () async {
      await _createSchedule(schedules, medicationId);
      final platform = _FakePlatform();
      final service = _service(
        profile: profile,
        medications: medications,
        schedules: schedules,
        doses: doses,
        platform: platform,
        permission: _FakePermission(NotificationPermissionStatus.denied),
      );

      expect(
        await service.permissionStatus(),
        NotificationPermissionStatus.denied,
      );
      await service.synchronize();

      expect(platform.pending, isEmpty);
      expect(platform.scheduledCalls, isEmpty);
    },
  );

  test(
    'permanently denied permission is exposed without background prompting',
    () async {
      final permission = _FakePermission(
        NotificationPermissionStatus.denied,
        requestedStatus: NotificationPermissionStatus.permanentlyDenied,
      );
      final service = _service(
        profile: profile,
        medications: medications,
        schedules: schedules,
        doses: doses,
        platform: _FakePlatform(),
        permission: permission,
      );

      expect(
        await service.requestPermission(),
        NotificationPermissionStatus.permanentlyDenied,
      );
      expect(
        await service.permissionStatus(),
        NotificationPermissionStatus.permanentlyDenied,
      );
      expect(permission.requestCount, 1);
    },
  );

  test('notification payload routes only valid dose event identifiers', () {
    expect(doseEventIdFromNotificationPayload(_payload(42)), 42);
    expect(doseEventIdFromNotificationPayload('not json'), isNull);
    expect(
      doseEventIdFromNotificationPayload(
        '{"kind":"unrelated","dose_event_id":42}',
      ),
      isNull,
    );
    expect(
      doseEventIdFromNotificationPayload(
        '{"kind":"medication_dose","dose_event_id":-2}',
      ),
      isNull,
    );
  });

  test('notification taps deliver the target dose identifier', () async {
    final platform = _FakePlatform()..launchPayload = _payload(42);
    final service = _service(
      profile: profile,
      medications: medications,
      schedules: schedules,
      doses: doses,
      platform: platform,
    );
    int? openedDoseId;

    final payload = await service.initialize(
      onTap: (payload) =>
          openedDoseId = doseEventIdFromNotificationPayload(payload),
    );
    platform.tap(payload);

    expect(openedDoseId, 42);
  });

  test('startup and resume reconcile local reminder changes', () async {
    final scheduleId = await _createSchedule(schedules, medicationId);
    final platform = _FakePlatform();
    final service = _service(
      profile: profile,
      medications: medications,
      schedules: schedules,
      doses: doses,
      platform: platform,
    );
    final container = ProviderContainer(
      overrides: [
        reminderNotificationServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(
      reminderNotificationControllerProvider.notifier,
    );

    await controller.initialize(onTap: (_) {});
    await controller.initialSync;
    expect(platform.pending, hasLength(30));
    expect(
      container.read(reminderNotificationControllerProvider).syncStatus,
      ReminderSyncStatus.synced,
    );

    await schedules.setActive(scheduleId, false);
    await controller.refreshAfterResume();

    expect(platform.pending, isEmpty);
    expect(
      container.read(reminderNotificationControllerProvider).syncStatus,
      ReminderSyncStatus.synced,
    );
  });

  testWidgets('notification tap opens local dose actions without HTTP', (
    tester,
  ) async {
    final event = DoseEvent(
      id: 42,
      medicationId: 1,
      scheduleId: 1,
      medicationName: 'Sample medicine',
      scheduledAt: DateTime.utc(2026, 12, 8, 15),
      scheduledTime: '15:00:00',
      timezone: 'UTC',
      quantity: '1',
      unit: 'tablet',
      status: 'scheduled',
    );
    final platform = _FakePlatform()..launchPayload = _payload(42);
    final service = _service(
      profile: profile,
      medications: medications,
      schedules: schedules,
      doses: doses,
      platform: platform,
      preferences: _FakePreferences(enabled: false),
    );
    final repository = _MemoryDoseRepository(database, event);
    final adapter = FixtureAdapter({});
    final dio = fixtureDio(adapter.responses)..httpClientAdapter = adapter;
    addTearDown(() => dio.close(force: true));
    final router = GoRouter(
      initialLocation: '/home',
      routes: [
        GoRoute(
          path: '/home',
          builder: (context, state) => const Scaffold(body: Text('Home')),
        ),
        GoRoute(
          path: '/dose-events/:eventId',
          builder: (context, state) => NotificationDoseScreen(
            eventId: int.parse(state.pathParameters['eventId']!),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appRouterProvider.overrideWithValue(router),
          reminderNotificationServiceProvider.overrideWithValue(service),
          doseEventProvider(42).overrideWith((ref) async => repository.event),
          doseEventRepositoryProvider.overrideWithValue(repository),
        ],
        child: const MediMateApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(platform.onTap, isNotNull);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/dose-events/42');
    expect(find.text('Dose reminder'), findsOneWidget);
    expect(find.text('Mark as taken'), findsOneWidget);
    expect(find.text('Mark as skipped'), findsOneWidget);
    await tester.tap(find.text('Mark as skipped'));
    await tester.pumpAndSettle();

    expect(repository.updatedStatus, 'skipped');
    expect(find.text('Current local status: Skipped'), findsOneWidget);
    expect(adapter.requests, isEmpty);
  });

  test('scheduling errors are surfaced to the controller', () async {
    await _createSchedule(schedules, medicationId);
    final platform = _FakePlatform()..failScheduling = true;
    final service = _service(
      profile: profile,
      medications: medications,
      schedules: schedules,
      doses: doses,
      platform: platform,
    );
    final container = ProviderContainer(
      overrides: [
        reminderNotificationServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(
      reminderNotificationControllerProvider.notifier,
    );

    await controller.initialize(onTap: (_) {});
    await controller.initialSync;

    final state = container.read(reminderNotificationControllerProvider);
    expect(state.syncStatus, ReminderSyncStatus.failed);
    expect(state.message, contains('notification scheduling failed'));
  });
}

Future<int> _createSchedule(
  ScheduleRepository repository,
  int medicationId, {
  String time = '15:00:00',
}) async =>
    (await repository.create(medicationId, _scheduleValues(time: time))).id;

Map<String, dynamic> _scheduleValues({
  required String time,
  String quantity = '1',
}) => {
  'scheduled_time': time,
  'dose_quantity': quantity,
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
  'start_date': '2026-12-01',
  'end_date': null,
};

ReminderNotificationService _service({
  required ProfileRepository profile,
  required MedicationRepository medications,
  required ScheduleRepository schedules,
  required DoseEventRepository doses,
  required _FakePlatform platform,
  _FakePermission? permission,
  _FakePreferences? preferences,
}) => ReminderNotificationService(
  profile: profile,
  medications: medications,
  schedules: schedules,
  doseEvents: doses,
  platform: platform,
  permission:
      permission ?? _FakePermission(NotificationPermissionStatus.granted),
  preferences: preferences ?? _FakePreferences(),
  clock: () => now,
);

final now = DateTime.utc(2026, 12, 8, 12);

String _payload(int id) => jsonEncode({
  'kind': 'medication_dose',
  'dose_event_id': id,
  'medication_id': 1,
});

class _FakePlatform implements ReminderNotificationPlatform {
  final Map<int, DoseEvent> scheduled = {};
  final Map<int, String?> pending = {};
  final Map<int, String> bodies = {};
  final List<int> scheduledCalls = [];
  final List<int> cancelled = [];
  void Function(String?)? onTap;
  String? launchPayload;
  bool notificationsAvailable = true;
  bool failScheduling = false;

  void tap(String? payload) => onTap?.call(payload);

  @override
  Future<void> initialize({required void Function(String?) onTap}) async {
    this.onTap = onTap;
  }

  @override
  Future<String?> initialNotificationPayload() async => launchPayload;

  @override
  Future<List<LocalNotificationRequest>> pendingRequests() async => [
    for (final entry in pending.entries)
      LocalNotificationRequest(id: entry.key, payload: entry.value),
  ];

  @override
  Future<bool> notificationsEnabled() async => notificationsAvailable;

  @override
  Future<bool> openNotificationSettings() async => true;

  @override
  Future<void> scheduleDose({
    required DoseEvent event,
    required bool showMedicationName,
  }) async {
    if (failScheduling) {
      throw StateError('notification scheduling failed');
    }
    scheduledCalls.add(event.id);
    scheduled[event.id] = event;
    final dose = '${event.quantity} ${event.unit}';
    bodies[event.id] = showMedicationName
        ? "It's time for $dose of ${event.medicationName}."
        : "It's time for your scheduled dose: $dose.";
    pending[event.id] = _expectedPayload(event, showMedicationName);
  }

  @override
  Future<void> cancel(int id) async {
    cancelled.add(id);
    pending.remove(id);
    scheduled.remove(id);
    bodies.remove(id);
  }
}

class _MemoryDoseRepository extends DoseEventRepository {
  _MemoryDoseRepository(AppDatabase database, this.event)
    : super(Future.value(database));

  DoseEvent event;
  String? updatedStatus;

  @override
  Future<DoseEvent> get(int eventId) async => event;

  @override
  Future<DoseEvent> updateStatus(
    int eventId,
    String status, {
    DateTime? actualTakenAt,
  }) async {
    updatedStatus = status;
    event = DoseEvent(
      id: event.id,
      medicationId: event.medicationId,
      scheduleId: event.scheduleId,
      medicationName: event.medicationName,
      scheduledAt: event.scheduledAt,
      scheduledTime: event.scheduledTime,
      timezone: event.timezone,
      quantity: event.quantity,
      unit: event.unit,
      status: status,
      actualTakenAt: status == 'taken' ? actualTakenAt ?? now : null,
    );
    return event;
  }
}

String _expectedPayload(DoseEvent event, bool showNames) => jsonEncode({
  'kind': 'medication_dose',
  'dose_event_id': event.id,
  'medication_id': event.medicationId,
  'signature': [
    event.scheduledAt.toUtc().toIso8601String(),
    event.quantity,
    event.unit,
    showNames ? event.medicationName : '',
  ].join('|'),
});

class _FakePermission implements NotificationPermissionGateway {
  _FakePermission(this.current, {this.requestedStatus});

  NotificationPermissionStatus current;
  final NotificationPermissionStatus? requestedStatus;
  int requestCount = 0;

  @override
  Future<NotificationPermissionStatus> status() async => current;

  @override
  Future<NotificationPermissionStatus> request() async {
    requestCount++;
    current = requestedStatus ?? current;
    return current;
  }
}

class _FakePreferences implements ReminderPreferenceStore {
  _FakePreferences({this.enabled = true, this.showMedicationNames = true});

  bool enabled;
  bool showMedicationNames;

  @override
  Future<ReminderPreferences> load() async => ReminderPreferences(
    enabled: enabled,
    showMedicationNames: showMedicationNames,
  );

  @override
  Future<void> setEnabled(bool value) async => enabled = value;

  @override
  Future<void> setShowMedicationNames(bool show) async =>
      showMedicationNames = show;
}
