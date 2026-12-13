import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:medimate_ai/core/errors/app_exception.dart';
import 'package:medimate_ai/features/safety/data/safety_assessment.dart';
import 'package:medimate_ai/features/safety/presentation/safety_screen.dart';
import 'package:medimate_ai/features/safety/providers.dart';

void main() {
  testWidgets('summary shows what needs review and when it was checked', (
    tester,
  ) async {
    await _mount(tester, _assessment());

    expect(find.text('2 things to review'), findsOneWidget);
    final assessedAt = tester.widget<Text>(
      find.byKey(const Key('safety-assessed-at')),
    );
    expect(assessedAt.data, contains('2 active medicines'));
    expect(assessedAt.data, contains('Updated'));
    // Internal check codes are never shown to the user.
    expect(find.textContaining('_detection'), findsNothing);
    expect(find.textContaining('_check'), findsNothing);
  });

  testWidgets('findings are explained in plain language with sources', (
    tester,
  ) async {
    await _mount(tester, _assessment());

    expect(find.text('Possible allergy: Acetaminophen'), findsOneWidget);
    expect(find.textContaining('(reaction: rash)'), findsOneWidget);
    final source = find.text('Where this comes from').first;
    await tester.ensureVisible(source);
    await tester.pumpAndSettle();
    await tester.tap(source);
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is SelectableText && widget.data == 'Backend allergy note.',
      ),
      findsOneWidget,
    );
    await _scrollTo(tester, find.text('Same ingredient twice: Acetaminophen'));
    expect(
      find.textContaining('These 2 medicines all contain'),
      findsOneWidget,
    );
  });

  testWidgets('unmatched medicines and unavailable interactions are clear', (
    tester,
  ) async {
    await _mount(tester, _assessment());
    await _scrollTo(tester, find.text('Needs your help'));
    await _scrollTo(tester, find.text('Brand unknown'));
    expect(find.text('Match'), findsOneWidget);

    await _scrollTo(tester, find.text('Drug interactions'));
    expect(find.text('Not available'), findsOneWidget);
    expect(
      find.textContaining('Ask your pharmacist whether your medicines'),
      findsOneWidget,
    );
  });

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

    expect(find.text('Nothing flagged in your records'), findsOneWidget);
    expect(
      find.textContaining('Drug interactions are not covered'),
      findsOneWidget,
    );
    expect(find.text('All Safe'), findsNothing);
    await _scrollTo(tester, find.textContaining('not medical advice'));
  });

  testWidgets('partly matched medicines are not shown as all clear', (
    tester,
  ) async {
    await _mount(
      tester,
      _assessment(duplicateFindings: const [], allergyFindings: const []),
    );

    expect(find.text('1 of 2 medicines checked'), findsOneWidget);
    expect(find.text('Nothing flagged in your records'), findsNothing);
  });

  testWidgets('empty state invites the user to add a medicine', (tester) async {
    await _mount(tester, _assessment(activeMedicationCount: 0));

    expect(find.text('No medicines to check yet'), findsOneWidget);
    expect(find.text('Add a medicine'), findsOneWidget);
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
      find.text('We couldn’t check your medicines right now.'),
      findsOneWidget,
    );
    expect(find.text('Try again'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(find.text('Checking your medicines…'), findsOneWidget);
    expect(find.text('2 things to review'), findsNothing);

    pending.complete(_assessment());
    await tester.pumpAndSettle();
    expect(find.text('2 things to review'), findsOneWidget);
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
      expect(find.text('2 things to review'), findsOneWidget);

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
      expect(find.text('Checking your medicines…'), findsOneWidget);
      expect(find.text('2 things to review'), findsNothing);

      nextAssessment.complete(_assessment());
      await tester.pumpAndSettle();
      expect(find.text('2 things to review'), findsOneWidget);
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
  int activeMedicationCount = 2,
}) => SafetyAssessment(
  assessmentTimestamp: DateTime.utc(2026, 12, 8, 3),
  assessmentStatus: 'partially_assessed',
  message: 'This assessment is not a safety clearance.',
  activeMedicationCount: activeMedicationCount,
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

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  final list = find.descendant(
    of: find.byType(SafetyScreen),
    matching: find.byType(ListView),
  );
  for (var attempt = 0; attempt < 12 && target.evaluate().isEmpty; attempt++) {
    await tester.drag(list.first, const Offset(0, -350));
    await tester.pumpAndSettle();
  }
  expect(target, findsWidgets);
  await tester.ensureVisible(target.first);
  await tester.pumpAndSettle();
}
