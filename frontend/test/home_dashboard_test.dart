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

  testWidgets('today screen shows doses, progress and low stock', (
    tester,
  ) async {
    _setMobileSize(tester);
    await _mount(
      tester,
      overrides: _overrides(
        doses: [
          _dose(1, 'Morning medicine', 'taken', actualTakenAt: DateTime.now()),
          _dose(2, 'Second medicine', 'skipped'),
          _dose(3, 'Third medicine', 'missed'),
          _dose(4, 'Long-named medicine for small screens', 'scheduled'),
        ],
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
      ),
    );

    expect(find.textContaining('Riya Singh'), findsOneWidget);
    expect(find.text('Today’s schedule'), findsOneWidget);
    expect(find.text('1 of 4 taken'), findsOneWidget);
    expect(find.byKey(const Key('home-dose-1')), findsOneWidget);
    expect(find.textContaining('Morning · '), findsOneWidget);
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.byKey(const Key('home-take-08:30:00')),
      240,
      scrollable: list,
    );
    expect(find.text('I took it'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('home-stock-21')),
      280,
      scrollable: list,
    );
    expect(find.textContaining('Remaining: 2 tablets'), findsOneWidget);
    _resetSize(tester);
  });

  testWidgets('one button covers every pending dose at that time', (
    tester,
  ) async {
    _setMobileSize(tester);
    await _mount(
      tester,
      overrides: _overrides(
        doses: [
          _dose(1, 'First', 'scheduled'),
          _dose(2, 'Second', 'scheduled'),
        ],
      ),
    );

    expect(find.byKey(const Key('home-take-08:30:00')), findsOneWidget);
    expect(find.text('I took them all'), findsOneWidget);
    _resetSize(tester);
  });

  testWidgets('a stock failure does not hide the dose schedule', (
    tester,
  ) async {
    _setMobileSize(tester);
    await _mount(
      tester,
      overrides: _overrides(
        doses: [_dose(1, 'Scheduled medicine', 'scheduled')],
        stockError: const AppException('Stock unavailable'),
      ),
    );

    expect(find.text('Scheduled medicine'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Stock unavailable'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Stock unavailable'), findsOneWidget);
    _resetSize(tester);
  });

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

  testWidgets('primary actions remain accessible from home and navigation', (
    tester,
  ) async {
    _setMobileSize(tester);
    await _mount(tester, overrides: _overrides());

    expect(find.byKey(const Key('home-view-reminders')), findsOneWidget);
    expect(find.byKey(const Key('home-action-add-medicine')), findsOneWidget);
    expect(find.byTooltip('Scan prescription'), findsOneWidget);
    expect(find.byKey(const Key('nav-My Medicines')), findsOneWidget);
    await tester.tap(find.byKey(const Key('nav-More')));
    await tester.pumpAndSettle();
    for (final label in ['AI Assistant', 'Safety', 'Profile']) {
      expect(find.byKey(Key('nav-$label')), findsOneWidget);
    }

    await tester.tap(find.byKey(const Key('nav-AI Assistant')));
    await tester.pumpAndSettle();
    expect(find.text('Ask a health question'), findsOneWidget);

    await tester.tap(find.byKey(const Key('nav-Today')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home-view-reminders')));
    await tester.pumpAndSettle();
    expect(find.text('Today’s schedule'), findsOneWidget);
    _resetSize(tester);
  });

  testWidgets('pull-to-refresh reloads independent dashboard providers', (
    tester,
  ) async {
    _setMobileSize(tester);
    var doseLoads = 0;
    var profileLoads = 0;
    var stockLoads = 0;
    await _mount(
      tester,
      overrides: [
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
        ..._sharedOverrides(),
      ],
    );
    expect([doseLoads, profileLoads, stockLoads], everyElement(1));

    await tester.drag(find.byType(ListView).first, const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(doseLoads, greaterThan(1));
    expect(profileLoads, greaterThan(1));
    expect(stockLoads, greaterThan(1));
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
  Object? stockError,
  DoseEvent? doseDetails,
}) => [
  medicationsProvider.overrideWith((ref) async => medications),
  todayDosesProvider.overrideWith((ref) async => doses),
  lowStockProvider.overrideWith((ref) async {
    if (stockError != null) throw stockError;
    return stock;
  }),
  profileProvider.overrideWith((ref) async => profile),
  safetyAssessmentProvider.overrideWith(
    (ref) async => safety ?? _safetyWithFinding(),
  ),
  if (doseDetails != null)
    doseEventProvider(doseDetails.id).overrideWith((ref) async => doseDetails),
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
  scheduledAt: DateTime.now().subtract(const Duration(minutes: 5)),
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
