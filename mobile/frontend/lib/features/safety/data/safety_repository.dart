import 'dart:convert';

import '../../../core/database/app_database.dart';
import '../../medications/data/medication_management_models.dart';
import '../../profile/data/profile_repository.dart';
import '../../reminders/data/profile_time.dart' as profile_time;
import 'safety_assessment.dart';

const _incompleteMessage =
    'This local review is not a safety clearance. Missing or unmatched '
    'information does not establish that a medicine is safe. Ask a pharmacist '
    'or qualified healthcare professional before making medication decisions.';
const _interactionUnavailableMessage =
    'No verified drug-interaction dataset is available in this app. An empty '
    'interaction list is not a no-interactions result and does not mean a '
    'combination is safe.';

class SafetyRepository {
  const SafetyRepository(this._database, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Future<AppDatabase> _database;
  final DateTime Function() _clock;

  Future<SafetyAssessment> assessment() async {
    final appDatabase = await _database;
    final database = await appDatabase.database;
    final now = _clock().toUtc();
    final timezoneName = await ProfileRepository(_database).timezone();
    final profileDate = profile_time.currentDateInTimezone(
      timezoneName,
      now: now,
    );
    final medicationRows = await database.query(
      'medications',
      where: 'status = ?',
      whereArgs: ['active'],
      orderBy: 'id',
    );
    final medications = medicationRows
        .where((row) => _isCurrentMedication(row, profileDate))
        .toList();
    final allergies = await database.query('allergies', orderBy: 'id');
    final resolutions = await database.query('medication_identity_resolutions');
    final resolutionByMedication = {
      for (final resolution in resolutions)
        resolution['medication_id']! as int: resolution,
    };

    final unresolvedMedications = <UnresolvedMedicationIdentity>[];
    final resolved = <_ResolvedMedication>[];
    for (final row in medications) {
      final medicationId = row['id']! as int;
      final name = row['medicine_name']! as String;
      final strength = row['strength'] as String?;
      final reference = SafetyMedicationReference(
        id: medicationId,
        name: name,
        strength: strength,
      );
      final resolution = resolutionByMedication[medicationId];
      final result = _readResolution(resolution, row);
      if (result case final issue?) {
        unresolvedMedications.add(
          UnresolvedMedicationIdentity(
            medication: reference,
            status: issue.status,
            reason: issue.reason,
          ),
        );
        continue;
      }
      final identity = _identityFromResolution(resolution!);
      if (identity == null ||
          identity.providerKey != 'rxnorm' ||
          identity.providerIdentifier.isEmpty ||
          identity.ingredients.isEmpty ||
          identity.ingredients.any(
            (ingredient) =>
                ingredient.termType != 'IN' ||
                !RegExp(r'^\d+$').hasMatch(ingredient.providerIdentifier),
          )) {
        unresolvedMedications.add(
          UnresolvedMedicationIdentity(
            medication: reference,
            status: 'unresolved',
            reason: 'verified_ingredient_mapping_missing_or_invalid',
          ),
        );
        continue;
      }
      if (strength != null &&
          _strengthTokens(strength).join('|') !=
              _strengthTokens(identity.strength).join('|')) {
        unresolvedMedications.add(
          UnresolvedMedicationIdentity(
            medication: reference,
            status: 'stale',
            reason: 'identity_strength_does_not_match_current_record',
          ),
        );
        continue;
      }
      resolved.add(_ResolvedMedication(reference, identity));
    }

    final duplicateFindings = _duplicateFindings(resolved);
    final allergyFindings = <AllergyConflictFinding>[];
    final unresolvedAllergies = <UnresolvedAllergyMapping>[];
    for (final allergy in allergies) {
      final allergyId = allergy['id']! as int;
      final description = allergy['name']! as String;
      final reaction = allergy['reaction'] as String?;
      var foundExactName = false;
      for (final medication in resolved) {
        for (final ingredient in medication.identity.ingredients) {
          if (_normalizeName(description) !=
              _normalizeName(ingredient.canonicalName)) {
            continue;
          }
          foundExactName = true;
          allergyFindings.add(
            AllergyConflictFinding(
              findingType: 'possible_exact_name_allergy_match',
              allergyId: allergyId,
              description: description,
              reaction: reaction,
              medication: medication.reference,
              ingredient: _ingredientReference(ingredient, medication.identity),
              message:
                  'The recorded allergy text exactly matches this RxNorm '
                  'ingredient name. This is a possible name match, not a '
                  'verified allergy assessment; contact a pharmacist or '
                  'healthcare professional.',
            ),
          );
        }
      }
      unresolvedAllergies.add(
        UnresolvedAllergyMapping(
          allergyId: allergyId,
          description: description,
          status: foundExactName
              ? 'possible_exact_name_match'
              : 'not_attempted',
          reason: foundExactName
              ? 'allergy_identity_not_independently_verified'
              : 'allergy_identity_not_resolved_offline',
        ),
      );
    }

    final resolvedCount = resolved.length;
    final identityStatus = medications.isEmpty
        ? 'unavailable'
        : unresolvedMedications.isEmpty
        ? 'performed'
        : resolvedCount > 0
        ? 'partial'
        : 'unavailable';
    final duplicateStatus = resolvedCount == 0
        ? 'unavailable'
        : unresolvedMedications.isEmpty
        ? 'performed'
        : 'partial';
    final allergyStatus = allergies.isEmpty
        ? 'unavailable'
        : resolvedCount == 0
        ? 'unavailable'
        : 'partial';
    final results = <SafetyCheckResult>[
      SafetyCheckResult(
        check: 'medication_identity_resolution',
        status: identityStatus,
        message: unresolvedMedications.isEmpty && medications.isNotEmpty
            ? 'Active medicine records have saved RxNorm identity snapshots.'
            : 'Only explicitly resolved, current RxNorm identities are used. '
                  'Unresolved or changed records were excluded.',
      ),
      SafetyCheckResult(
        check: 'duplicate_ingredient_detection',
        status: duplicateStatus,
        message: duplicateStatus == 'unavailable'
            ? 'No current verified ingredient identities are available for this comparison.'
            : 'Compared exact RxNorm ingredient identifiers in current saved identities. '
                  'This is not a clinical safety assessment.',
      ),
      SafetyCheckResult(
        check: 'allergy_conflict_detection',
        status: allergyStatus,
        message: allergyStatus == 'unavailable'
            ? allergies.isEmpty
                  ? 'No allergy records are on file; missing entries do not mean no allergies.'
                  : 'No current verified medicine ingredient identities are available.'
            : 'Compared recorded allergy text for exact name matches against saved '
                  'RxNorm ingredients. Allergy names were not independently resolved.',
      ),
      const SafetyCheckResult(
        check: 'drug_drug_interaction_check',
        status: 'unavailable',
        message: _interactionUnavailableMessage,
      ),
    ];
    final checksPerformed = results
        .where(
          (result) =>
              result.status == 'performed' || result.status == 'partial',
        )
        .map((result) => result.check)
        .toList();
    final checksUnavailable = results
        .where((result) => result.status == 'unavailable')
        .map(
          (result) => UnavailableCheck(
            check: result.check,
            reason: result.message,
            errorCode: result.check == 'drug_drug_interaction_check'
                ? 'no_verified_interaction_dataset'
                : null,
          ),
        )
        .toList();
    final assessmentStatus = medications.isEmpty
        ? 'no_active_medications'
        : checksPerformed.isEmpty
        ? 'no_meaningful_assessment'
        : checksUnavailable.isEmpty
        ? 'completed'
        : 'partially_assessed';
    final assessmentMessage = switch (assessmentStatus) {
      'no_active_medications' =>
        'No active medicine record is within its inclusive start and end dates '
            'for the profile timezone.',
      'no_meaningful_assessment' =>
        'No meaningful medicine identity or ingredient checks could be '
            'performed because the required identity information is unavailable.',
      _ => _incompleteMessage,
    };

    return SafetyAssessment(
      assessmentTimestamp: now,
      assessmentStatus: assessmentStatus,
      message: assessmentMessage,
      activeMedicationCount: medications.length,
      duplicateFindings: duplicateFindings,
      allergyFindings: allergyFindings,
      unresolvedMedicationIdentities: unresolvedMedications,
      unresolvedAllergyMappings: unresolvedAllergies,
      interactionStatus: 'unavailable',
      interactionProviders: const [
        InteractionProviderStatus(
          name: 'No verified interaction dataset',
          role: 'interactions',
          status: 'unavailable',
          jurisdiction: null,
          coverageDescription:
              'RxNorm is terminology only. It does not provide comprehensive '
              'drug-drug interaction checking.',
          structuredInteractions: false,
        ),
      ],
      interactionFindings: const [],
      checksPerformed: checksPerformed,
      checksUnavailable: checksUnavailable,
      checkResults: results,
    );
  }

  static bool _isCurrentMedication(
    Map<String, Object?> medication,
    DateTime profileDate,
  ) {
    final today = _day(profileDate);
    final startDate = medication['start_date'] as String?;
    final endDate = medication['end_date'] as String?;
    return (startDate == null ||
            !_day(DateTime.parse(startDate)).isAfter(today)) &&
        (endDate == null || !_day(DateTime.parse(endDate)).isBefore(today));
  }

  static DateTime _day(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day);

  static _ResolutionIssue? _readResolution(
    Map<String, Object?>? resolution,
    Map<String, Object?> medication,
  ) {
    if (resolution == null) {
      return const _ResolutionIssue(
        status: 'not_attempted',
        reason: 'identity_resolution_not_attempted',
      );
    }
    if (resolution['status'] != 'resolved' ||
        resolution['original_medicine_name'] != medication['medicine_name'] ||
        resolution['original_strength'] != medication['strength'] ||
        resolution['original_dosage_form'] != medication['dosage_form'] ||
        resolution['original_route'] != medication['route']) {
      return _ResolutionIssue(
        status: resolution['status'] == 'resolved'
            ? 'stale'
            : resolution['status']! as String,
        reason: resolution['status'] == 'resolved'
            ? 'identity_resolution_does_not_match_current_record'
            : 'identity_resolution_not_resolved',
      );
    }
    return null;
  }

  static MedicationIdentity? _identityFromResolution(
    Map<String, Object?> resolution,
  ) {
    final decoded = jsonDecode(resolution['result_json']! as String);
    if (decoded is! Map ||
        decoded.keys.any((key) => key is! String) ||
        decoded['identity'] is! Map) {
      return null;
    }
    try {
      return MedicationIdentity.fromJson(
        Map<String, dynamic>.from(decoded['identity'] as Map),
      );
    } on TypeError {
      return null;
    }
  }

  static List<DuplicateIngredientFinding> _duplicateFindings(
    List<_ResolvedMedication> medications,
  ) {
    final byIdentifier =
        <
          String,
          ({
            MedicationIdentity identity,
            List<SafetyMedicationReference> medications,
          })
        >{};
    for (final medication in medications) {
      for (final ingredient in medication.identity.ingredients) {
        final current = byIdentifier[ingredient.providerIdentifier];
        if (current == null) {
          byIdentifier[ingredient.providerIdentifier] = (
            identity: medication.identity,
            medications: [medication.reference],
          );
        } else if (!current.medications.any(
          (item) => item.id == medication.reference.id,
        )) {
          current.medications.add(medication.reference);
        }
      }
    }
    return [
      for (final entry in byIdentifier.entries)
        if (entry.value.medications.length > 1)
          DuplicateIngredientFinding(
            ingredient: _ingredientReference(
              MedicationIngredientIdentity(
                providerIdentifier: entry.key,
                canonicalName: entry.value.identity.ingredients
                    .firstWhere((item) => item.providerIdentifier == entry.key)
                    .canonicalName,
                termType: 'IN',
              ),
              entry.value.identity,
            ),
            medications: entry.value.medications,
            message:
                'These active records share the same RxNorm ingredient identifier. '
                'Review the records with a pharmacist; this is not a safety clearance.',
          ),
    ];
  }

  static IngredientReference _ingredientReference(
    MedicationIngredientIdentity ingredient,
    MedicationIdentity identity,
  ) => IngredientReference(
    name: ingredient.canonicalName,
    identifier: ingredient.providerIdentifier,
    sourceUrl: identity.sourceUrl,
    providerKey: identity.providerKey,
    providerVersion: identity.providerVersion,
  );

  static String _normalizeName(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

  static List<String> _strengthTokens(String? value) => value == null
      ? const []
      : RegExp(
              r'\d+(?:\.\d+)?\s*(?:mcg|ug|mg|g|kg|ml|l|meq|mmol|units?|%)',
              caseSensitive: false,
            )
            .allMatches(value)
            .map(
              (match) => match[0]!.replaceAll(RegExp(r'\s+'), '').toLowerCase(),
            )
            .toList();
}

class _ResolvedMedication {
  const _ResolvedMedication(this.reference, this.identity);

  final SafetyMedicationReference reference;
  final MedicationIdentity identity;
}

class _ResolutionIssue {
  const _ResolutionIssue({required this.status, required this.reason});

  final String status;
  final String reason;
}
