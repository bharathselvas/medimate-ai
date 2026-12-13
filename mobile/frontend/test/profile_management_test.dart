import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:medimate_ai/features/profile/data/profile_models.dart';
import 'package:medimate_ai/features/profile/data/profile_repository.dart';
import 'package:medimate_ai/features/profile/data/profile_repository_exception.dart';
import 'package:medimate_ai/features/profile/presentation/profile_screen.dart';
import 'package:medimate_ai/features/profile/providers.dart';
import 'package:medimate_ai/features/reminders/data/reminder_notifications.dart';
import 'package:medimate_ai/features/reminders/data/profile_time.dart';
import 'package:medimate_ai/features/reminders/providers.dart';
import 'package:medimate_ai/features/safety/data/safety_assessment.dart';
import 'package:medimate_ai/features/safety/providers.dart';

import 'support/fixture_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MemoryProfileRepository repository;
  late FixtureAdapter adapter;
  late Dio dio;

  setUp(() {
    repository = _MemoryProfileRepository();
    adapter = FixtureAdapter({});
    dio = Dio(BaseOptions(baseUrl: 'https://fixture.test'))
      ..httpClientAdapter = adapter;
  });

  tearDown(() {
    dio.close();
  });

  testWidgets('profile, allergy and condition overview loads local records', (
    tester,
  ) async {
    _setMobileSize(tester);
    repository.profileRecord = const HealthProfile(
      id: 1,
      fullName: 'Taylor Example',
      dateOfBirth: '1990-04-03',
      age: 36,
      sex: 'female',
      timezone: 'Asia/Kolkata',
    );
    repository.allergyRecords.add(
      const AllergyRecord(
        id: 1,
        name: 'Pollen',
        reaction: 'Sneezing',
        severity: 'mild',
        notes: 'Seasonal',
      ),
    );
    repository.conditionRecords.add(
      const ConditionRecord(
        id: 1,
        name: 'Asthma',
        notes: 'User-entered record',
        diagnosedDate: '2010-05-01',
      ),
    );
    await _mount(tester, repository: repository, dio: dio);
    expect(find.text('Taylor Example'), findsOneWidget);
    expect(find.textContaining('Sex: female'), findsOneWidget);
    expect(find.textContaining('Time zone: Asia/Kolkata'), findsOneWidget);
    expect(find.text('Pollen'), findsOneWidget);
    expect(find.textContaining('Reaction: Sneezing'), findsOneWidget);
    expect(find.textContaining('Notes: Seasonal'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text('Asthma'), findsOneWidget);
    expect(find.textContaining('Diagnosed: 2010-05-01'), findsOneWidget);
    expect(adapter.requests, isEmpty);
    _resetSize(tester);
  });

  testWidgets('creates profile and validates timezone locally', (tester) async {
    _setMobileSize(tester);
    await _mount(tester, repository: repository, dio: dio);
    expect(find.text('No personal profile yet'), findsOneWidget);

    await tester.tap(find.byKey(const Key('edit-profile')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('profile-name')), 'Taylor');
    await tester.enterText(
      find.byKey(const Key('profile-timezone')),
      'not/a-zone',
    );
    await tester.tap(find.byKey(const Key('save-profile')));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid IANA time zone'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('profile-timezone')), 'UTC');
    await tester.tap(find.byKey(const Key('save-profile')));
    await tester.pumpAndSettle();
    expect(find.text('Taylor'), findsOneWidget);
    expect((await repository.profile())?.timezone, 'UTC');
    expect(adapter.requests, isEmpty);
    _resetSize(tester);
  });

  testWidgets('updates profile and resynchronizes enabled reminders', (
    tester,
  ) async {
    _setMobileSize(tester);
    await repository.saveProfile(fullName: 'Taylor', timezone: 'Asia/Kolkata');
    final reminderController = _TrackingReminderController();
    await _mount(
      tester,
      repository: repository,
      dio: dio,
      reminderController: reminderController,
    );
    await tester.tap(find.byKey(const Key('edit-profile')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('profile-name')),
      'Taylor Updated',
    );
    await tester.enterText(find.byKey(const Key('profile-timezone')), 'UTC');
    await tester.tap(find.byKey(const Key('save-profile')));
    await tester.pumpAndSettle();

    expect(find.text('Taylor Updated'), findsOneWidget);
    expect(reminderController.synchronizationCalls, 1);
    expect(adapter.requests, isEmpty);
    _resetSize(tester);
  });

  testWidgets('allergy CRUD and duplicate validation are local', (
    tester,
  ) async {
    _setMobileSize(tester);
    var safetyLoads = 0;
    await _mount(
      tester,
      repository: repository,
      dio: dio,
      watchSafety: true,
      safetyLoads: () => safetyLoads++,
    );
    await tester.pumpAndSettle();
    expect(safetyLoads, 1);

    await tester.tap(find.byKey(const Key('add-allergy')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('allergy-name')), 'Pollen');
    await tester.enterText(find.byType(TextFormField).at(1), 'Sneezing');
    await tester.enterText(find.byType(TextFormField).at(2), 'Seasonal');
    await tester.tap(find.byKey(const Key('save-allergy')));
    await tester.pumpAndSettle();
    expect(find.text('Pollen'), findsOneWidget);
    expect(find.textContaining('Reaction: Sneezing'), findsOneWidget);
    expect(find.textContaining('Notes: Seasonal'), findsOneWidget);
    expect(safetyLoads, greaterThan(1));

    await tester.tap(find.byKey(const Key('add-allergy')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('allergy-name')), 'pOlLeN');
    await tester.tap(find.byKey(const Key('save-allergy')));
    await tester.pumpAndSettle();
    expect(
      find.text('An allergy with this name already exists.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('allergy-name')))
          .controller
          ?.text,
      'pOlLeN',
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('allergy-1-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(1), 'Itching');
    await tester.tap(find.byKey(const Key('save-allergy')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Reaction: Itching'), findsOneWidget);

    await tester.tap(find.byKey(const Key('allergy-1-delete')));
    await tester.pumpAndSettle();
    expect(find.text('Delete allergy?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('confirm-delete')));
    await tester.pumpAndSettle();
    expect(find.text('Pollen'), findsNothing);
    expect(adapter.requests, isEmpty);
    _resetSize(tester);
  });

  testWidgets('condition CRUD and duplicate validation are local', (
    tester,
  ) async {
    _setMobileSize(tester);
    await _mount(tester, repository: repository, dio: dio);
    await tester.tap(find.byKey(const Key('add-condition')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('condition-name')), 'Asthma');
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'User-entered record',
    );
    await tester.tap(find.byKey(const Key('save-condition')));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text('Asthma'), findsOneWidget);
    expect(find.textContaining('Notes: User-entered record'), findsOneWidget);

    await tester.tap(find.byKey(const Key('add-condition')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('condition-name')), 'ASTHMA');
    await tester.tap(find.byKey(const Key('save-condition')));
    await tester.pumpAndSettle();
    expect(
      find.text('A condition with this name already exists.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('condition-1-edit')));
    await tester.tap(find.byKey(const Key('condition-1-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(1), 'Updated notes');
    await tester.tap(find.byKey(const Key('save-condition')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Notes: Updated notes'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('condition-1-delete')));
    await tester.tap(find.byKey(const Key('condition-1-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-delete')));
    await tester.pumpAndSettle();
    expect(find.text('Asthma'), findsNothing);
    expect(adapter.requests, isEmpty);
    _resetSize(tester);
  });

  testWidgets('empty sections and manual refresh use local storage', (
    tester,
  ) async {
    _setMobileSize(tester);
    await _mount(tester, repository: repository, dio: dio);
    expect(
      find.text('No allergy records are stored on this device.'),
      findsOneWidget,
    );
    await tester.drag(find.byType(ListView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Refresh profile'));
    await tester.pumpAndSettle();
    expect(adapter.requests, isEmpty);
    _resetSize(tester);
  });
}

Future<void> _mount(
  WidgetTester tester, {
  required _MemoryProfileRepository repository,
  required Dio dio,
  bool watchSafety = false,
  void Function()? safetyLoads,
  _TrackingReminderController? reminderController,
}) async {
  final safety = SafetyAssessment(
    assessmentStatus: 'partially_completed',
    message: 'Not a safety clearance.',
    activeMedicationCount: 0,
    duplicateFindings: const [],
    allergyFindings: const [],
    unresolvedMedicationIdentities: const [],
    unresolvedAllergyMappings: const [],
    interactionStatus: 'unavailable',
    interactionProviders: const [],
    checksPerformed: const [],
    checksUnavailable: const [],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        profileRepositoryProvider.overrideWithValue(repository),
        if (reminderController != null)
          reminderNotificationControllerProvider.overrideWith(
            () => reminderController,
          ),
        if (safetyLoads != null)
          safetyAssessmentProvider.overrideWith((ref) async {
            safetyLoads();
            return safety;
          }),
      ],
      child: MaterialApp(
        home: watchSafety
            ? Scaffold(
                body: Column(
                  children: [
                    const Expanded(child: ProfileScreen()),
                    Consumer(
                      builder: (context, ref, _) {
                        ref.watch(safetyAssessmentProvider);
                        return const SizedBox(height: 1);
                      },
                    ),
                  ],
                ),
              )
            : const ProfileScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _MemoryProfileRepository implements ProfileRepository {
  HealthProfile? profileRecord;
  final List<AllergyRecord> allergyRecords = [];
  final List<ConditionRecord> conditionRecords = [];

  @override
  Future<ProfileOverview> load() async => ProfileOverview(
    profile: profileRecord,
    allergies: await allergies(),
    conditions: await conditions(),
  );

  @override
  Future<HealthProfile?> profile() async => profileRecord;

  @override
  Future<List<AllergyRecord>> allergies() async =>
      List.unmodifiable(allergyRecords);

  @override
  Future<List<ConditionRecord>> conditions() async =>
      List.unmodifiable(conditionRecords);

  @override
  Future<String> timezone() async => profileRecord?.timezone ?? 'UTC';

  @override
  Future<HealthProfile> saveProfile({
    String? fullName,
    String? dateOfBirth,
    String? sex,
    required String timezone,
  }) async {
    try {
      timezoneLocation(timezone);
    } on Exception {
      throw const ProfileRepositoryException(
        ProfileRepositoryError.invalidInput,
        'Enter a valid IANA time zone.',
      );
    }
    return profileRecord = HealthProfile(
      id: 1,
      fullName: _optionalText(fullName),
      dateOfBirth: dateOfBirth,
      sex: _optionalText(sex),
      timezone: timezone,
    );
  }

  @override
  Future<AllergyRecord> saveAllergy({
    int? id,
    required String name,
    String? reaction,
    String? severity,
    String? notes,
  }) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      throw const ProfileRepositoryException(
        ProfileRepositoryError.invalidInput,
        'Enter a name using 1 to 200 characters.',
      );
    }
    if (allergyRecords.any(
      (record) =>
          record.id != id &&
          record.name.toLowerCase() == trimmedName.toLowerCase(),
    )) {
      throw const ProfileRepositoryException(
        ProfileRepositoryError.duplicateAllergy,
        'A allergy with this name already exists.',
      );
    }
    final record = AllergyRecord(
      id: id ?? (allergyRecords.isEmpty ? 1 : allergyRecords.last.id + 1),
      name: trimmedName,
      reaction: _optionalText(reaction),
      severity: severity,
      notes: _optionalText(notes),
    );
    allergyRecords.removeWhere((value) => value.id == id);
    allergyRecords.add(record);
    return record;
  }

  @override
  Future<void> deleteAllergy(int id) async {
    allergyRecords.removeWhere((record) => record.id == id);
  }

  @override
  Future<ConditionRecord> saveCondition({
    int? id,
    required String name,
    String? notes,
    String? diagnosedDate,
  }) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      throw const ProfileRepositoryException(
        ProfileRepositoryError.invalidInput,
        'Enter a name using 1 to 200 characters.',
      );
    }
    if (conditionRecords.any(
      (record) =>
          record.id != id &&
          record.name.toLowerCase() == trimmedName.toLowerCase(),
    )) {
      throw const ProfileRepositoryException(
        ProfileRepositoryError.duplicateCondition,
        'A condition with this name already exists.',
      );
    }
    final record = ConditionRecord(
      id: id ?? (conditionRecords.isEmpty ? 1 : conditionRecords.last.id + 1),
      name: trimmedName,
      notes: _optionalText(notes),
      diagnosedDate: diagnosedDate,
    );
    conditionRecords.removeWhere((value) => value.id == id);
    conditionRecords.add(record);
    return record;
  }

  @override
  Future<void> deleteCondition(int id) async {
    conditionRecords.removeWhere((record) => record.id == id);
  }

  String? _optionalText(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }
}

class _TrackingReminderController extends ReminderNotificationController {
  int synchronizationCalls = 0;

  @override
  ReminderNotificationState build() => const ReminderNotificationState(
    initialized: true,
    enabled: true,
    permission: NotificationPermissionStatus.granted,
  );

  @override
  Future<void> synchronize() async {
    synchronizationCalls++;
  }
}

void _setMobileSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
}

void _resetSize(WidgetTester tester) {
  tester.view.resetPhysicalSize();
  tester.view.resetDevicePixelRatio();
}
