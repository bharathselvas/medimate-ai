import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:medimate_ai/app.dart';
import 'package:medimate_ai/core/errors/app_exception.dart';
import 'package:medimate_ai/features/assistant/providers.dart';
import 'package:medimate_ai/features/home/data/dose_event.dart';
import 'package:medimate_ai/features/home/providers.dart';
import 'package:medimate_ai/features/medications/data/medication.dart';
import 'package:medimate_ai/features/medications/data/medication_management_models.dart';
import 'package:medimate_ai/features/medications/providers.dart';
import 'package:medimate_ai/features/profile/data/profile_models.dart';
import 'package:medimate_ai/features/profile/providers.dart';
import 'package:medimate_ai/features/safety/data/safety_assessment.dart';
import 'package:medimate_ai/features/safety/providers.dart';

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  testWidgets(
    'dashboard displays local profile, schedule, progress, medicines, stock, and safety',
    (tester) async {
      _setMobileSize(tester);
      final doses = [
        _dose(1, 'Morning medicine', 'taken', actualTakenAt: DateTime.now()),
        _dose(2, 'Second medicine', 'skipped'),
        _dose(3, 'Third medicine', 'missed'),
        _dose(4, 'Long-named medicine for small screens', 'scheduled'),
      ];
      await _mount(
        tester,
        overrides: _overrides(
          medications: [
            const Medication(
              id: 21,
              name: 'Current medicine',
              status: 'active',
              strength: '10 mg',
              frequency: 'Once daily',
            ),
            const Medication(id: 22, name: 'Paused medicine', status: 'paused'),
          ],
          doses: doses,
          profile: const HealthProfile(
            id: 1,
            fullName: 'Riya Singh',
            timezone: 'Asia/Kolkata',
          ),
          stock: const [
            MedicationStock(
              medicationId: 21,
              medicineName: 'Current medicine',
              stockStatus: 'low',
              currentQuantity: '2',
              quantityUnit: 'tablets',
              estimatedDaysRemaining: '3.5',
            ),
          ],
          safety: _safetyWithFinding(),
        ),
      );

      expect(find.textContaining('Riya Singh'), findsOneWidget);
      expect(find.text('Today’s schedule'), findsOneWidget);
      expect(find.byKey(const Key('home-dose-1')), findsOneWidget);
      expect(find.text('Taken'), findsWidgets);
      expect(find.text('Skipped'), findsWidgets);
      expect(find.text('Missed'), findsWidgets);
      expect(find.text('Scheduled'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Remaining'),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Remaining'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('1 active medicine'),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('1 active medicine'), findsOneWidget);
      expect(find.text('Current medicine'), findsWidgets);

      await tester.scrollUntilVisible(
        find.byKey(const Key('home-stock-21')),
        280,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('Remaining: 2 tablets'), findsOneWidget);
      expect(find.textContaining('Estimated 3.5 days left'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text(
          'Interaction checking unavailable. Medication interactions could not be verified.',
        ),
        280,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('1 finding returned'), findsOneWidget);
      expect(
        find.textContaining('Interaction checking unavailable.'),
        findsOneWidget,
      );
      _resetSize(tester);
    },
  );

  testWidgets(
    'a safety or medication failure does not hide the dose schedule',
    (tester) async {
      _setMobileSize(tester);
      final dose = _dose(1, 'Scheduled medicine', 'scheduled');
      await _mount(
        tester,
        overrides: _overrides(
          doses: [dose],
          medicationError: const AppException('Medicines unavailable'),
          safetyError: const AppException('Safety service unavailable'),
        ),
      );

      expect(find.text('Scheduled medicine'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Medicines unavailable'),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Medicines unavailable'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Safety service unavailable'),
        280,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Safety service unavailable'), findsOneWidget);
      _resetSize(tester);
    },
  );

  testWidgets('dose tile opens the existing dose-tracking route', (
    tester,
  ) async {
    _setMobileSize(tester);
    final dose = _dose(17, 'Medicine in the schedule', 'scheduled');
    await _mount(
      tester,
      overrides: _overrides(doses: [dose], doseDetails: dose),
    );

    await tester.tap(find.byKey(const Key('home-dose-17')));
    await tester.pumpAndSettle();
    expect(find.text('Dose reminder'), findsOneWidget);
    expect(find.text('Medicine in the schedule'), findsOneWidget);
    _resetSize(tester);
  });

  testWidgets('active medicine opens its existing detail screen', (
    tester,
  ) async {
    _setMobileSize(tester);
    final medication = const Medication(
      id: 21,
      name: 'Current medicine',
      status: 'active',
    );
    await _mount(
      tester,
      overrides: _overrides(
        medications: [medication],
        medicationDetails: MedicationDetails(
          medication: medication,
          schedules: const [],
          doseEvents: const [],
          stock: const MedicationStock(
            medicationId: 21,
            medicineName: 'Current medicine',
            stockStatus: 'unknown',
          ),
          stockTransactions: const [],
          identity: MedicationIdentityResult.notAttempted('Current medicine'),
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('home-medication-21')),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byKey(const Key('home-medication-21')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home-medication-21')));
    await tester.pumpAndSettle();
    expect(find.text('Medicine details'), findsOneWidget);
    expect(find.text('Current medicine'), findsOneWidget);
    _resetSize(tester);
  });

  testWidgets('Home quick action opens the existing assistant screen', (
    tester,
  ) async {
    _setMobileSize(tester);
    await _mount(tester, overrides: _overrides());

    await tester.scrollUntilVisible(
      find.byKey(const Key('home-action-assistant')),
      320,
      scrollable: find.byType(Scrollable).first,
    );
    for (final key in [
      'home-action-add-medicine',
      'home-action-medicines',
      'home-action-assistant',
      'home-action-reminders',
      'home-action-scan-prescription',
      'home-action-prescription-history',
    ]) {
      expect(find.byKey(Key(key)), findsOneWidget);
    }
    await tester.ensureVisible(find.byKey(const Key('home-action-assistant')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home-action-assistant')));
    await tester.pumpAndSettle();
    expect(find.text('Ask a health question'), findsOneWidget);

    await tester.tap(find.byKey(const Key('nav-Home')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('home-action-reminders')),
      320,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byKey(const Key('home-action-reminders')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home-action-reminders')));
    await tester.pumpAndSettle();
    expect(find.text('Today’s schedule'), findsOneWidget);
    _resetSize(tester);
  });

  testWidgets('pull-to-refresh reloads independent dashboard providers', (
    tester,
  ) async {
    _setMobileSize(tester);
    var medicationLoads = 0;
    var doseLoads = 0;
    var profileLoads = 0;
    var stockLoads = 0;
    var safetyLoads = 0;
    await _mount(
      tester,
      overrides: [
        medicationsProvider.overrideWith((ref) async {
          medicationLoads++;
          return const <Medication>[];
        }),
        todayDosesProvider.overrideWith((ref) async {
          doseLoads++;
          return <DoseEvent>[];
        }),
        profileProvider.overrideWith((ref) async {
          profileLoads++;
          return null;
        }),
        lowStockProvider.overrideWith((ref) async {
          stockLoads++;
          return const <MedicationStock>[];
        }),
        safetyAssessmentProvider.overrideWith((ref) async {
          safetyLoads++;
          return _safetyWithFinding();
        }),
        ..._sharedOverrides(),
      ],
    );
    expect([
      medicationLoads,
      doseLoads,
      profileLoads,
      stockLoads,
      safetyLoads,
    ], everyElement(1));

    await tester.drag(find.byType(ListView).first, const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(medicationLoads, greaterThan(1));
    expect(doseLoads, greaterThan(1));
    expect(profileLoads, greaterThan(1));
    expect(stockLoads, greaterThan(1));
    expect(safetyLoads, greaterThan(1));
    _resetSize(tester);
  });
}

Future<void> _mount(
  WidgetTester tester, {
  required List<Override> overrides,
}) async {
  await tester.pumpWidget(
    ProviderScope(overrides: overrides, child: const MediMateApp()),
  );
  await tester.pumpAndSettle();
}

List<Override> _overrides({
  List<Medication> medications = const [],
  List<DoseEvent> doses = const [],
  List<MedicationStock> stock = const [],
  HealthProfile? profile,
  SafetyAssessment? safety,
  Object? medicationError,
  Object? safetyError,
  DoseEvent? doseDetails,
  MedicationDetails? medicationDetails,
}) => [
  medicationsProvider.overrideWith((ref) async {
    if (medicationError != null) throw medicationError;
    return medications;
  }),
  todayDosesProvider.overrideWith((ref) async => doses),
  lowStockProvider.overrideWith((ref) async => stock),
  profileProvider.overrideWith((ref) async => profile),
  safetyAssessmentProvider.overrideWith((ref) async {
    if (safetyError != null) throw safetyError;
    return safety ?? _safetyWithFinding();
  }),
  if (doseDetails != null)
    doseEventProvider(doseDetails.id).overrideWith((ref) async => doseDetails),
  if (medicationDetails != null)
    medicationDetailsProvider(medicationDetails.medication.id)
        .overrideWith((ref) async => medicationDetails),
  ..._sharedOverrides(),
];

List<Override> _sharedOverrides() => [
  chatSessionsProvider.overrideWith((ref) async => []),
  profileOverviewProvider.overrideWith(
    (ref) async =>
        const ProfileOverview(profile: null, allergies: [], conditions: []),
  ),
];

DoseEvent _dose(
  int id,
  String name,
  String status, {
  DateTime? actualTakenAt,
}) => DoseEvent(
  id: id,
  medicationId: 21,
  scheduleId: id,
  medicationName: name,
  scheduledAt: DateTime.now().add(const Duration(hours: 1)),
  scheduledTime: '08:30:00',
  timezone: 'Asia/Kolkata',
  quantity: '1',
  unit: 'tablet',
  status: status,
  actualTakenAt: actualTakenAt,
);

SafetyAssessment _safetyWithFinding() => SafetyAssessment(
  assessmentStatus: 'partially_completed',
  message: 'Not a safety clearance.',
  activeMedicationCount: 1,
  duplicateFindings: const [
    DuplicateIngredientFinding(
      ingredient: IngredientReference(
        name: 'Acetaminophen',
        identifier: '161',
        sourceUrl: 'https://example.test/ingredient',
      ),
      medications: [
        SafetyMedicationReference(id: 21, name: 'Current medicine'),
      ],
      message: 'Duplicate ingredient finding from local review.',
    ),
  ],
  allergyFindings: const [],
  unresolvedMedicationIdentities: const [],
  unresolvedAllergyMappings: const [],
  interactionStatus: 'unavailable',
  interactionProviders: const [],
  checksPerformed: const ['duplicate_ingredient_detection'],
  checksUnavailable: const [],
);

void _setMobileSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
}

void _resetSize(WidgetTester tester) {
  tester.view.resetPhysicalSize();
  tester.view.resetDevicePixelRatio();
}
