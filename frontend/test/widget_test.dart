import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:medimate_ai/app.dart';
import 'package:medimate_ai/core/errors/app_exception.dart';
import 'package:medimate_ai/features/assistant/providers.dart';
import 'package:medimate_ai/features/home/data/dose_event.dart';
import 'package:medimate_ai/features/home/providers.dart';
import 'package:medimate_ai/features/medications/data/medication_management_models.dart';
import 'package:medimate_ai/features/medications/providers.dart';
import 'package:medimate_ai/features/profile/data/profile_models.dart';
import 'package:medimate_ai/features/profile/providers.dart';
import 'package:medimate_ai/features/safety/data/safety_assessment.dart';
import 'package:medimate_ai/features/safety/presentation/safety_screen.dart';
import 'package:medimate_ai/features/safety/providers.dart';

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  testWidgets('main navigation opens all five destinations', (tester) async {
    _setMobileSize(tester);
    await tester.pumpWidget(
      ProviderScope(overrides: _overrides(), child: const MediMateApp()),
    );
    await tester.pumpAndSettle();
    expect(find.text('Your care, in one place.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('nav-My Medicines')));
    await tester.pumpAndSettle();
    expect(find.text('No medicines yet'), findsOneWidget);

    await tester.tap(find.byKey(const Key('nav-AI Assistant')));
    await tester.pumpAndSettle();
    expect(find.text('Ask a health question'), findsOneWidget);

    await tester.tap(find.byKey(const Key('nav-Safety')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Interaction checking unavailable'),
      350,
      scrollable: find
          .descendant(
            of: find.byType(SafetyScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Interaction checking unavailable'), findsOneWidget);

    await tester.tap(find.byKey(const Key('nav-Profile')));
    await tester.pumpAndSettle();
    expect(find.text('No personal profile yet'), findsOneWidget);

    await tester.tap(find.byKey(const Key('nav-Home')));
    await tester.pumpAndSettle();
    expect(find.text('Your care, in one place.'), findsOneWidget);
    _resetSize(tester);
  });

  testWidgets('home shows loading then an honest empty state', (tester) async {
    _setMobileSize(tester);
    final completer = Completer<List<DoseEvent>>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides(
          dosesOverride: todayDosesProvider.overrideWith(
            (ref) => completer.future,
          ),
        ),
        child: const MediMateApp(),
      ),
    );
    await tester.pump();
    expect(find.text('Loading today’s doses'), findsOneWidget);

    completer.complete(const <DoseEvent>[]);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Your medication list is empty.'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Your medication list is empty.'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, 700));
    await tester.pumpAndSettle();
    expect(find.textContaining('No dose records for today.'), findsOneWidget);
    _resetSize(tester);
  });

  testWidgets('home renders a local data failure state', (tester) async {
    _setMobileSize(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides(
          dosesOverride: todayDosesProvider.overrideWith(
            (ref) async => throw const AppException('Local data unavailable'),
          ),
        ),
        child: const MediMateApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Local data unavailable'), findsOneWidget);
    expect(find.byTooltip('Retry section'), findsOneWidget);
    _resetSize(tester);
  });
}

List<Override> _overrides({Override? dosesOverride}) => [
  medicationsProvider.overrideWith((ref) async => []),
  dosesOverride ??
      todayDosesProvider.overrideWith((ref) async => const <DoseEvent>[]),
  lowStockProvider.overrideWith((ref) async => const <MedicationStock>[]),
  chatSessionsProvider.overrideWith((ref) async => []),
  safetyAssessmentProvider.overrideWith(
    (ref) async => const SafetyAssessment(
      assessmentStatus: 'partially_completed',
      message: 'Not a safety clearance.',
      activeMedicationCount: 0,
      duplicateFindings: [],
      allergyFindings: [],
      unresolvedMedicationIdentities: [],
      unresolvedAllergyMappings: [],
      interactionStatus: 'unavailable',
      interactionProviders: [],
      checksPerformed: [],
      checksUnavailable: [],
    ),
  ),
  profileOverviewProvider.overrideWith(
    (ref) async =>
        const ProfileOverview(profile: null, allergies: [], conditions: []),
  ),
  profileProvider.overrideWith((ref) async => null),
];

void _setMobileSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
}

void _resetSize(WidgetTester tester) {
  tester.view.resetPhysicalSize();
  tester.view.resetDevicePixelRatio();
}
