import 'package:flutter_test/flutter_test.dart';
import 'package:medimate_ai/features/home/data/dose_event.dart';
import 'package:medimate_ai/features/medications/data/medication.dart';
import 'package:medimate_ai/features/safety/data/safety_assessment.dart';

void main() {
  test('medication model reads record fields and decimal strings', () {
    final medication = Medication.fromJson({
      'id': 12,
      'medicine_name': 'Example medicine',
      'generic_name': null,
      'strength': '5 mg',
      'dosage': '1.5',
      'dosage_unit': 'tablet',
      'route': 'oral',
      'frequency': 'once daily',
      'status': 'active',
    });

    expect(medication.name, 'Example medicine');
    expect(medication.dosage, '1.5');
    expect(medication.status, 'active');
  });

  test('dose event model reads local time and scheduled status', () {
    final event = DoseEvent.fromJson({
      'id': 4,
      'schedule_id': 2,
      'medication_id': 12,
      'medicine_name': 'Example medicine',
      'scheduled_at': '2026-12-08T03:30:00Z',
      'scheduled_time': '09:00:00',
      'timezone': 'Asia/Kolkata',
      'dose_quantity': '1',
      'dose_unit': 'tablet',
      'status': 'scheduled',
      'actual_taken_at': null,
      'notes': null,
      'created_at': '2026-12-08T03:00:00Z',
      'updated_at': '2026-12-08T03:00:00Z',
    });

    expect(event.medicationName, 'Example medicine');
    expect(event.scheduledTime, '09:00:00');
    expect(event.status, 'scheduled');
  });

  test('safety model retains unavailable interaction state', () {
    final assessment = SafetyAssessment.fromJson({
      'assessment_timestamp': '2026-12-08T03:00:00Z',
      'assessment_status': 'partially_completed',
      'assessment_message': 'Not a safety clearance.',
      'active_medication_count': 0,
      'duplicate_ingredient_findings': [],
      'allergy_conflict_findings': [],
      'unresolved_medication_identities': [],
      'unresolved_allergy_mappings': [],
      'interaction_status': 'unavailable',
      'interaction_provider_status': [
        {
          'provider_key': null,
          'provider_name': 'No verified provider configured',
          'dataset_name': null,
          'role': 'interactions',
          'jurisdiction': null,
          'coverage_description': 'Unavailable',
          'access_url': null,
          'documentation_url': null,
          'license_url': null,
          'license_summary': 'Not configured',
          'structured_interactions': false,
          'status': 'unavailable',
          'dataset_version': null,
          'data_updated_at': null,
          'checked_at': null,
          'error_code': 'no_interaction_provider_configured',
        },
      ],
      'interaction_findings': null,
      'checks_performed': ['duplicate_ingredient_detection'],
      'checks_unavailable': [
        {
          'check': 'drug_drug_interaction_check',
          'reason': 'No verified dataset is available.',
          'error_code': 'no_interaction_provider_configured',
        },
      ],
      'check_results': [],
    });

    expect(assessment.interactionStatus, 'unavailable');
    expect(assessment.interactionProviders.single.status, 'unavailable');
    expect(assessment.interactionProviders.single.role, 'interactions');
    expect(assessment.assessmentTimestamp, isNotNull);
    expect(assessment.interactionFindings, isNull);
    expect(
      assessment.checksUnavailable.single.check,
      'drug_drug_interaction_check',
    );
  });

  test(
    'safety model retains backend findings, provenance, and check results',
    () {
      final assessment = SafetyAssessment.fromJson({
        'assessment_timestamp': '2026-12-08T03:00:00Z',
        'assessment_status': 'partially_completed',
        'assessment_message': 'This assessment is not a safety clearance.',
        'active_medication_count': 2,
        'duplicate_ingredient_findings': [
          {
            'finding_type': 'duplicate_active_ingredient',
            'ingredient': {
              'provider_key': 'rxnorm',
              'provider_identifier': '161',
              'canonical_name': 'Acetaminophen',
              'source_url': 'https://example.test/ingredient',
              'provider_version': 'RxNorm test',
            },
            'medications': [
              {
                'medication_id': 3,
                'medicine_name': 'Medicine A',
                'strength': '500 mg',
              },
            ],
            'message': 'Backend finding.',
          },
        ],
        'allergy_conflict_findings': [
          {
            'finding_type': 'verified_ingredient_allergy_match',
            'allergy_id': 9,
            'original_description': 'Acetaminophen allergy',
            'reaction': 'rash',
            'medication': {
              'medication_id': 3,
              'medicine_name': 'Medicine A',
              'strength': null,
            },
            'ingredient': {
              'provider_key': 'rxnorm',
              'provider_identifier': '161',
              'canonical_name': 'Acetaminophen',
              'source_url': 'https://example.test/ingredient',
              'provider_version': null,
            },
            'message': 'Backend allergy finding.',
          },
        ],
        'unresolved_medication_identities': [
          {
            'medication': {
              'medication_id': 5,
              'medicine_name': 'Unknown brand',
              'strength': null,
            },
            'status': 'ambiguous',
            'reason_code': 'multiple_candidates',
          },
        ],
        'unresolved_allergy_mappings': [
          {
            'allergy_id': 10,
            'original_description': 'Unmatched allergy',
            'status': 'unresolved',
            'reason_code': 'no_exact_match',
          },
        ],
        'interaction_status': 'unavailable',
        'interaction_provider_status': [],
        'interaction_findings': null,
        'checks_performed': ['duplicate_ingredient_detection'],
        'checks_unavailable': [],
        'check_results': [
          {
            'check': 'duplicate_ingredient_detection',
            'status': 'partial',
            'message': 'Only matched ingredients were compared.',
          },
        ],
      });

      expect(assessment.findingCount, 2);
      expect(assessment.unresolvedCount, 2);
      expect(
        assessment.duplicateFindings.single.ingredient.providerKey,
        'rxnorm',
      );
      expect(assessment.allergyFindings.single.reaction, 'rash');
      expect(
        assessment.unresolvedMedicationIdentities.single.status,
        'ambiguous',
      );
      expect(assessment.checkResults.single.status, 'partial');
    },
  );

  test('missing optional safety response fields remain unknown, not zero', () {
    final assessment = SafetyAssessment.fromJson({
      'assessment_status': 'unavailable',
      'assessment_message': 'No checks completed.',
      'duplicate_ingredient_findings': [],
      'allergy_conflict_findings': [],
      'unresolved_medication_identities': [],
      'unresolved_allergy_mappings': [],
      'interaction_status': 'unavailable',
      'interaction_provider_status': [
        {
          'provider_name': 'Interaction provider',
          'status': 'unavailable',
          'data_updated_at': null,
          'checked_at': null,
          'error_code': null,
        },
      ],
      'interaction_findings': null,
    });

    expect(assessment.assessmentTimestamp, isNull);
    expect(assessment.activeMedicationCount, isNull);
    expect(assessment.checksPerformed, isEmpty);
    expect(assessment.checkResults, isEmpty);
    expect(assessment.interactionProviders.single.checkedAt, isNull);
  });

  test('interaction findings parse the backend identity ingredient shape', () {
    final assessment = SafetyAssessment.fromJson({
      'assessment_timestamp': '2026-12-08T03:00:00Z',
      'assessment_status': 'partially_completed',
      'assessment_message': 'Not a safety clearance.',
      'active_medication_count': 2,
      'duplicate_ingredient_findings': [],
      'allergy_conflict_findings': [],
      'unresolved_medication_identities': [],
      'unresolved_allergy_mappings': [],
      'interaction_status': 'records_found',
      'interaction_provider_status': [],
      'interaction_findings': [
        {
          'provider_key': 'test-provider',
          'dataset_version': '2026',
          'provider_record_id': 'record-1',
          'ingredient_a': {
            'provider_identifier': '100',
            'canonical_name': 'Ingredient A',
            'term_type': 'IN',
          },
          'ingredient_b': {
            'provider_identifier': '200',
            'canonical_name': 'Ingredient B',
            'term_type': 'IN',
          },
          'severity': 'moderate',
          'description': 'Backend interaction description.',
          'source_reference_url': 'https://example.test/interaction',
          'source_locator': 'section 2',
        },
      ],
      'checks_performed': ['drug_drug_interaction_check'],
      'checks_unavailable': [],
      'check_results': [
        {
          'check': 'drug_drug_interaction_check',
          'status': 'performed',
          'message': 'Records returned.',
        },
      ],
    });

    final finding = assessment.interactionFindings!.single;
    expect(finding.ingredientA.providerIdentifier, '100');
    expect(finding.ingredientB.canonicalName, 'Ingredient B');
    expect(finding.severity, 'moderate');
    expect(assessment.checkResults.single.status, 'performed');
  });
}
