import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:medimate_ai/core/errors/app_exception.dart';
import 'package:medimate_ai/features/safety/data/safety_assessment.dart';
import 'package:medimate_ai/features/safety/presentation/safety_screen.dart';
import 'package:medimate_ai/features/safety/providers.dart';

void main() {
  testWidgets(
    'dashboard displays the returned status, local timestamp, and counts',
    (tester) async {
      await _mount(tester, _assessment());

      expect(find.text('partially_completed'), findsOneWidget);
      expect(
        find.text(
          'Last assessed: ${_timestampText(DateTime.utc(2026, 12, 8, 3))}',
        ),
        findsOneWidget,
      );
      expect(find.text('2 active medicines assessed'), findsOneWidget);
      expect(find.text('Findings'), findsOneWidget);
      expect(find.text('Unresolved records'), findsOneWidget);
      expect(find.text('Checks performed or partial'), findsOneWidget);
      expect(find.text('Checks unavailable'), findsOneWidget);
    },
  );

  testWidgets('duplicate and allergy findings preserve source details', (
    tester,
  ) async {
    await _mount(tester, _assessment());
    await _scrollTo(tester, find.text('duplicate_active_ingredient'));

    expect(find.text('duplicate_active_ingredient'), findsOneWidget);
    expect(find.text('Acetaminophen'), findsOneWidget);
    expect(find.text('Backend duplicate note.'), findsOneWidget);
    expect(find.text('Provider identifier: 161'), findsWidgets);
    expect(find.textContaining('RxNorm version 1'), findsOneWidget);

    await _scrollTo(tester, find.text('verified_ingredient_allergy_match'));
    expect(find.text('verified_ingredient_allergy_match'), findsOneWidget);
    expect(find.text('Recorded reaction: rash'), findsOneWidget);
    expect(find.text('Backend allergy note.'), findsOneWidget);
  });

  testWidgets(
    'unresolved records and unavailable interaction checking are clear',
    (tester) async {
      await _mount(tester, _assessment());
      await _scrollTo(tester, find.text('Interaction checking unavailable'));
      expect(find.textContaining('cannot currently verify'), findsOneWidget);
      expect(
        find.textContaining('does not mean this combination is safe'),
        findsOneWidget,
      );
      expect(find.text('No verified interaction dataset'), findsOneWidget);

      await _scrollTo(tester, find.text('Brand unknown'));

      expect(find.text('Brand unknown'), findsOneWidget);
      expect(find.textContaining('Status: ambiguous'), findsOneWidget);
      expect(find.text('Unresolved allergy'), findsOneWidget);
    },
  );

  testWidgets('no findings do not produce an all-safe or no-risk claim', (
    tester,
  ) async {
    await _mount(
      tester,
      _assessment(
        duplicateFindings: const [],
        allergyFindings: const [],
        unresolvedMedicationIdentities: const [],
        unresolvedAllergyMappings: const [],
        checksPerformed: const ['duplicate_ingredient_detection'],
        checksUnavailable: const [],
        checkResults: const [
          SafetyCheckResult(
            check: 'duplicate_ingredient_detection',
            status: 'performed',
            message: 'Screening completed for resolved identities.',
          ),
        ],
      ),
    );
    await _scrollTo(
      tester,
      find.textContaining('No findings were identified by checks reported'),
    );

    expect(
      find.textContaining('No findings were identified by checks reported'),
      findsOneWidget,
    );
    expect(find.text('All Safe'), findsNothing);
    expect(
      find.textContaining('not establish that all medicines are safe'),
      findsWidgets,
    );
  });

  testWidgets('loading and retry states replace stale assessment data', (
    tester,
  ) async {
    final pending = Completer<SafetyAssessment>();
    var calls = 0;
    await tester.pumpWidget(
      ProviderScope(
        retry: (retryCount, error) => null,
        overrides: [
          safetyAssessmentProvider.overrideWith((ref) {
            calls++;
            if (calls == 1) {
              throw const AppException('Local review unavailable');
            }
            return pending.future;
          }),
        ],
        child: const MaterialApp(home: SafetyScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Could not review local medicine records.'),
      findsOneWidget,
    );
    expect(find.text('Try again'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(find.text('Reviewing local medicine records'), findsOneWidget);
    expect(find.text('partially_completed'), findsNothing);

    pending.complete(_assessment());
    await tester.pumpAndSettle();
    expect(find.text('partially_completed'), findsOneWidget);
  });

  testWidgets('pull-to-refresh refreshes the local assessment', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          safetyAssessmentProvider.overrideWith((ref) async {
            calls++;
            return _assessment();
          }),
        ],
        child: const MaterialApp(home: SafetyScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, 1);

    await tester.drag(find.byType(ListView).first, const Offset(0, 420));
    await tester.pumpAndSettle();

    expect(calls, greaterThan(1));
  });

  testWidgets(
    'refresh hides prior results until the new assessment completes',
    (tester) async {
      final nextAssessment = Completer<SafetyAssessment>();
      var calls = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            safetyAssessmentProvider.overrideWith((ref) {
              calls++;
              return calls == 1 ? _assessment() : nextAssessment.future;
            }),
          ],
          child: const MaterialApp(home: SafetyScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('partially_completed'), findsOneWidget);

      await tester.drag(
        find
            .descendant(
              of: find.byType(SafetyScreen),
              matching: find.byType(ListView),
            )
            .first,
        const Offset(0, 420),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(calls, 2);
      expect(
        find.text('Updating local review; previous data is hidden'),
        findsOneWidget,
      );
      expect(find.text('partially_completed'), findsNothing);

      nextAssessment.complete(_assessment());
      await tester.pumpAndSettle();
      expect(find.text('partially_completed'), findsOneWidget);
    },
  );
}

Future<void> _mount(WidgetTester tester, SafetyAssessment assessment) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        safetyAssessmentProvider.overrideWith((ref) async => assessment),
      ],
      child: const MaterialApp(home: SafetyScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

SafetyAssessment _assessment({
  List<DuplicateIngredientFinding>? duplicateFindings,
  List<AllergyConflictFinding>? allergyFindings,
  List<UnresolvedMedicationIdentity>? unresolvedMedicationIdentities,
  List<UnresolvedAllergyMapping>? unresolvedAllergyMappings,
  List<String> checksPerformed = const [
    'duplicate_ingredient_detection',
    'allergy_conflict_detection',
  ],
  List<UnavailableCheck> checksUnavailable = const [
    UnavailableCheck(
      check: 'drug_drug_interaction_check',
      reason: 'No verified interaction dataset is configured.',
      errorCode: 'no_interaction_provider_configured',
    ),
  ],
  List<SafetyCheckResult> checkResults = const [
    SafetyCheckResult(
      check: 'duplicate_ingredient_detection',
      status: 'partial',
      message: 'Only resolved medicine identities were compared.',
    ),
    SafetyCheckResult(
      check: 'allergy_conflict_detection',
      status: 'partial',
      message: 'Allergy matches require verified ingredient identities.',
    ),
    SafetyCheckResult(
      check: 'drug_drug_interaction_check',
      status: 'unavailable',
      message: 'No interaction provider is configured.',
    ),
  ],
}) => SafetyAssessment(
  assessmentTimestamp: DateTime.utc(2026, 12, 8, 3),
  assessmentStatus: 'partially_completed',
  message: 'This assessment is not a safety clearance.',
  activeMedicationCount: 2,
  duplicateFindings:
      duplicateFindings ??
      const [
        DuplicateIngredientFinding(
          findingType: 'duplicate_active_ingredient',
          ingredient: IngredientReference(
            name: 'Acetaminophen',
            identifier: '161',
            sourceUrl: 'https://example.test/ingredient',
            providerKey: 'rxnorm',
            providerVersion: 'RxNorm version 1',
          ),
          medications: [
            SafetyMedicationReference(
              id: 8,
              name: 'Medicine A',
              strength: '500 mg',
            ),
            SafetyMedicationReference(
              id: 9,
              name: 'Medicine B',
              strength: '250 mg',
            ),
          ],
          message: 'Backend duplicate note.',
        ),
      ],
  allergyFindings:
      allergyFindings ??
      const [
        AllergyConflictFinding(
          findingType: 'verified_ingredient_allergy_match',
          allergyId: 3,
          description: 'Acetaminophen allergy',
          reaction: 'rash',
          medication: SafetyMedicationReference(
            id: 8,
            name: 'Medicine A',
            strength: '500 mg',
          ),
          ingredient: IngredientReference(
            name: 'Acetaminophen',
            identifier: '161',
            sourceUrl: 'https://example.test/ingredient',
            providerKey: 'rxnorm',
          ),
          message: 'Backend allergy note.',
        ),
      ],
  unresolvedMedicationIdentities:
      unresolvedMedicationIdentities ??
      const [
        UnresolvedMedicationIdentity(
          medication: SafetyMedicationReference(id: 10, name: 'Brand unknown'),
          status: 'ambiguous',
          reason: 'multiple_identity_candidates',
        ),
      ],
  unresolvedAllergyMappings:
      unresolvedAllergyMappings ??
      const [
        UnresolvedAllergyMapping(
          allergyId: 4,
          description: 'Unresolved allergy',
          status: 'unresolved',
          reason: 'no_exact_match',
        ),
      ],
  interactionStatus: 'unavailable',
  interactionProviders: const [
    InteractionProviderStatus(
      providerKey: null,
      name: 'No verified interaction dataset',
      datasetName: null,
      role: 'interactions',
      coverageDescription: 'Unavailable',
      licenseSummary: 'Not configured',
      structuredInteractions: false,
      status: 'unavailable',
      errorCode: 'no_interaction_provider_configured',
    ),
  ],
  checksPerformed: checksPerformed,
  checksUnavailable: checksUnavailable,
  checkResults: checkResults,
);

String _timestampText(DateTime timestamp) {
  final local = timestamp.toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '${local.year}-$month-$day $hour:$minute (local time)';
}

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  final list = find.descendant(
    of: find.byType(SafetyScreen),
    matching: find.byType(ListView),
  );
  for (var attempt = 0; attempt < 12 && target.evaluate().isEmpty; attempt++) {
    await tester.drag(list.first, const Offset(0, -350));
    await tester.pumpAndSettle();
  }
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}
