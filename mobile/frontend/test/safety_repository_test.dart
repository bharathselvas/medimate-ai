import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medimate_ai/core/database/app_database.dart';
import 'package:medimate_ai/features/medications/data/medication_management_models.dart';
import 'package:medimate_ai/features/medications/data/medication_related_repository.dart';
import 'package:medimate_ai/features/medications/data/medication_repository.dart';
import 'package:medimate_ai/features/safety/data/safety_repository.dart';
import 'package:medimate_ai/features/profile/data/profile_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory directory;
  late AppDatabase database;
  late MedicationRelatedRepository identityRepository;
  late MedicationRepository medicationRepository;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('local-safety-test-');
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}/safety.sqlite',
    );
    identityRepository = MedicationRelatedRepository(
      Future.value(database),
      Dio(),
    );
    medicationRepository = MedicationRepository(Future.value(database));
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  test('matches only exact verified ingredient IDs and marks interactions unavailable', () async {
    final first = await medicationRepository.create({
      'medicine_name': 'Pain tablet A',
      'strength': '500 mg',
      'instructions': '',
    });
    final second = await medicationRepository.create({
      'medicine_name': 'Pain tablet B',
      'strength': '500mg',
      'instructions': '',
    });
    await identityRepository.saveResolution(first, _resolved(first.name));
    await identityRepository.saveResolution(second, _resolved(second.name));
    final db = await database.database;
    await db.insert('allergies', {
      'name': 'Acetaminophen',
      'normalized_name': 'acetaminophen',
      'reaction': 'Rash',
      'severity': 'unknown',
      'notes': null,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });

    final assessment = await SafetyRepository(Future.value(database))
        .assessment();

    expect(assessment.assessmentStatus, 'partially_assessed');
    expect(assessment.duplicateFindings, hasLength(1));
    expect(assessment.duplicateFindings.single.ingredient.identifier, '161');
    expect(assessment.allergyFindings, hasLength(2));
    expect(
      assessment.allergyFindings.first.findingType,
      'possible_exact_name_allergy_match',
    );
    expect(assessment.unresolvedAllergyMappings, hasLength(1));
    expect(assessment.interactionStatus, 'unavailable');
    expect(
      assessment.checkResults
          .singleWhere((item) => item.check == 'drug_drug_interaction_check')
          .status,
      'unavailable',
    );
    expect(assessment.message, contains('not a safety clearance'));
  });

  test(
    'stale strength and unresolved identities never create a safe status',
    () async {
      final medication = await medicationRepository.create({
        'medicine_name': 'Pain tablet',
        'strength': '250 mg',
        'instructions': '',
      });
      await identityRepository.saveResolution(
        medication,
        _resolved(medication.name, identityStrength: '500mg'),
      );

      final assessment = await SafetyRepository(Future.value(database))
          .assessment();

      expect(assessment.unresolvedMedicationIdentities, hasLength(1));
      expect(assessment.unresolvedMedicationIdentities.single.status, 'stale');
      expect(assessment.duplicateFindings, isEmpty);
      expect(assessment.assessmentStatus, 'no_meaningful_assessment');
      expect(assessment.interactionStatus, 'unavailable');
    },
  );

  test('date bounds are inclusive in the profile timezone', () async {
    final profile = ProfileRepository(Future.value(database));
    await profile.saveProfile(timezone: 'Asia/Tokyo');
    await medicationRepository.create({
      'medicine_name': 'Starts today locally',
      'start_date': '2026-01-07',
    });
    await medicationRepository.create({
      'medicine_name': 'Ends today locally',
      'end_date': '2026-01-07',
    });
    await medicationRepository.create({
      'medicine_name': 'Starts tomorrow',
      'start_date': '2026-01-08',
    });
    await medicationRepository.create({
      'medicine_name': 'Expired yesterday',
      'end_date': '2026-01-06',
    });

    final assessment = await SafetyRepository(
      Future.value(database),
      clock: () => DateTime.utc(2026, 1, 6, 16),
    ).assessment();

    expect(assessment.activeMedicationCount, 2);
    expect(assessment.assessmentStatus, 'no_meaningful_assessment');
    expect(
      assessment.unresolvedMedicationIdentities.map(
        (item) => item.medication.name,
      ),
      ['Starts today locally', 'Ends today locally'],
    );
  });

  test(
    'no current active medicines has a distinct assessment status',
    () async {
      await medicationRepository.create({
        'medicine_name': 'Future medicine',
        'start_date': '2027-01-01',
      });
      await medicationRepository.create({
        'medicine_name': 'Paused medicine',
        'status': 'paused',
      });

      final assessment = await SafetyRepository(
        Future.value(database),
        clock: () => DateTime.utc(2026, 12, 8),
      ).assessment();

      expect(assessment.activeMedicationCount, 0);
      expect(assessment.assessmentStatus, 'no_active_medications');
    },
  );
}

MedicationIdentityResult _resolved(
  String name, {
  String identityStrength = '500mg',
}) => MedicationIdentityResult(
  originalMedicineName: name,
  status: 'resolved',
  message: 'Unique terminology match.',
  identity: MedicationIdentity(
    providerKey: 'rxnorm',
    providerIdentifier: '100001',
    canonicalName: 'Acetaminophen $identityStrength Oral Tablet',
    termType: 'SBD',
    strength: identityStrength,
    sourceUrl: 'https://rxnav.nlm.nih.gov/REST/rxcui/100001/properties.json',
    providerVersion: '2026-12',
    ingredients: const [
      MedicationIngredientIdentity(
        providerIdentifier: '161',
        canonicalName: 'Acetaminophen',
        termType: 'IN',
      ),
    ],
  ),
  candidates: const [],
  providerVersion: '2026-12',
);
