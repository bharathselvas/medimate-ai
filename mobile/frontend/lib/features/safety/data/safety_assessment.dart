class SafetyAssessment {
  const SafetyAssessment({
    required this.assessmentStatus,
    required this.message,
    this.activeMedicationCount,
    required this.duplicateFindings,
    required this.allergyFindings,
    required this.unresolvedMedicationIdentities,
    required this.unresolvedAllergyMappings,
    required this.interactionStatus,
    required this.interactionProviders,
    required this.checksPerformed,
    required this.checksUnavailable,
    this.assessmentTimestamp,
    this.interactionFindings,
    this.checkResults = const [],
  });

  final DateTime? assessmentTimestamp;
  final String assessmentStatus;
  final String message;
  final int? activeMedicationCount;
  final List<DuplicateIngredientFinding> duplicateFindings;
  final List<AllergyConflictFinding> allergyFindings;
  final List<UnresolvedMedicationIdentity> unresolvedMedicationIdentities;
  final List<UnresolvedAllergyMapping> unresolvedAllergyMappings;
  final String interactionStatus;
  final List<InteractionProviderStatus> interactionProviders;
  final List<DrugInteractionFinding>? interactionFindings;
  final List<String> checksPerformed;
  final List<UnavailableCheck> checksUnavailable;
  final List<SafetyCheckResult> checkResults;

  int get findingCount =>
      duplicateFindings.length +
      allergyFindings.length +
      (interactionFindings?.length ?? 0);

  int get unresolvedCount =>
      unresolvedMedicationIdentities.length + unresolvedAllergyMappings.length;

  factory SafetyAssessment.fromJson(Map<String, dynamic> json) =>
      SafetyAssessment(
        assessmentTimestamp: _dateTimeOrNull(json['assessment_timestamp']),
        assessmentStatus: json['assessment_status'] as String,
        message: json['assessment_message'] as String? ?? '',
        activeMedicationCount: json['active_medication_count'] as int?,
        duplicateFindings: _parseList(
          json['duplicate_ingredient_findings'],
          DuplicateIngredientFinding.fromJson,
        ),
        allergyFindings: _parseList(
          json['allergy_conflict_findings'],
          AllergyConflictFinding.fromJson,
        ),
        unresolvedMedicationIdentities: _parseList(
          json['unresolved_medication_identities'],
          UnresolvedMedicationIdentity.fromJson,
        ),
        unresolvedAllergyMappings: _parseList(
          json['unresolved_allergy_mappings'],
          UnresolvedAllergyMapping.fromJson,
        ),
        interactionStatus: json['interaction_status'] as String,
        interactionProviders: _parseList(
          json['interaction_provider_status'],
          InteractionProviderStatus.fromJson,
        ),
        interactionFindings: json['interaction_findings'] == null
            ? null
            : _parseList(
                json['interaction_findings'],
                DrugInteractionFinding.fromJson,
              ),
        checksPerformed: (json['checks_performed'] as List<dynamic>? ?? [])
            .cast<String>(),
        checksUnavailable: _parseList(
          json['checks_unavailable'],
          UnavailableCheck.fromJson,
        ),
        checkResults: _parseList(
          json['check_results'],
          SafetyCheckResult.fromJson,
        ),
      );
}

class IngredientReference {
  const IngredientReference({
    required this.name,
    required this.identifier,
    required this.sourceUrl,
    this.providerKey,
    this.providerVersion,
  });

  final String name;
  final String identifier;
  final String sourceUrl;
  final String? providerKey;
  final String? providerVersion;

  factory IngredientReference.fromJson(Map<String, dynamic> json) =>
      IngredientReference(
        name: json['canonical_name'] as String,
        identifier: json['provider_identifier'] as String,
        sourceUrl: json['source_url'] as String,
        providerKey: json['provider_key'] as String?,
        providerVersion: json['provider_version'] as String?,
      );
}

class SafetyMedicationReference {
  const SafetyMedicationReference({
    required this.id,
    required this.name,
    this.strength,
  });

  final int id;
  final String name;
  final String? strength;

  factory SafetyMedicationReference.fromJson(Map<String, dynamic> json) =>
      SafetyMedicationReference(
        id: json['medication_id'] as int,
        name: json['medicine_name'] as String,
        strength: json['strength'] as String?,
      );
}

class DuplicateIngredientFinding {
  const DuplicateIngredientFinding({
    required this.ingredient,
    required this.medications,
    required this.message,
    this.findingType = 'duplicate_active_ingredient',
  });

  final String findingType;
  final IngredientReference ingredient;
  final List<SafetyMedicationReference> medications;
  final String message;

  factory DuplicateIngredientFinding.fromJson(Map<String, dynamic> json) =>
      DuplicateIngredientFinding(
        findingType:
            json['finding_type'] as String? ?? 'duplicate_active_ingredient',
        ingredient: IngredientReference.fromJson(
          json['ingredient'] as Map<String, dynamic>,
        ),
        medications: _parseList(
          json['medications'],
          SafetyMedicationReference.fromJson,
        ),
        message: json['message'] as String,
      );
}

class AllergyConflictFinding {
  const AllergyConflictFinding({
    required this.description,
    required this.medication,
    required this.ingredient,
    required this.message,
    this.findingType = 'verified_ingredient_allergy_match',
    this.allergyId,
    this.reaction,
  });

  final String findingType;
  final int? allergyId;
  final String description;
  final String? reaction;
  final SafetyMedicationReference medication;
  final IngredientReference ingredient;
  final String message;

  factory AllergyConflictFinding.fromJson(Map<String, dynamic> json) =>
      AllergyConflictFinding(
        findingType:
            json['finding_type'] as String? ??
            'verified_ingredient_allergy_match',
        allergyId: json['allergy_id'] as int?,
        description: json['original_description'] as String,
        reaction: json['reaction'] as String?,
        medication: SafetyMedicationReference.fromJson(
          json['medication'] as Map<String, dynamic>,
        ),
        ingredient: IngredientReference.fromJson(
          json['ingredient'] as Map<String, dynamic>,
        ),
        message: json['message'] as String,
      );
}

class UnresolvedMedicationIdentity {
  const UnresolvedMedicationIdentity({
    required this.medication,
    required this.status,
    required this.reason,
  });

  final SafetyMedicationReference medication;
  final String status;
  final String reason;

  factory UnresolvedMedicationIdentity.fromJson(Map<String, dynamic> json) =>
      UnresolvedMedicationIdentity(
        medication: SafetyMedicationReference.fromJson(
          json['medication'] as Map<String, dynamic>,
        ),
        status: json['status'] as String,
        reason: json['reason_code'] as String,
      );
}

class UnresolvedAllergyMapping {
  const UnresolvedAllergyMapping({
    required this.description,
    required this.status,
    required this.reason,
    this.allergyId,
  });

  final int? allergyId;
  final String description;
  final String status;
  final String reason;

  factory UnresolvedAllergyMapping.fromJson(Map<String, dynamic> json) =>
      UnresolvedAllergyMapping(
        allergyId: json['allergy_id'] as int?,
        description: json['original_description'] as String,
        status: json['status'] as String,
        reason: json['reason_code'] as String,
      );
}

class InteractionProviderStatus {
  const InteractionProviderStatus({
    required this.name,
    required this.status,
    this.providerKey,
    this.datasetName,
    this.role,
    this.jurisdiction,
    this.coverageDescription,
    this.accessUrl,
    this.documentationUrl,
    this.licenseUrl,
    this.licenseSummary,
    this.structuredInteractions,
    this.datasetVersion,
    this.dataUpdatedAt,
    this.checkedAt,
    this.errorCode,
  });

  final String? providerKey;
  final String name;
  final String? datasetName;
  final String? role;
  final String? jurisdiction;
  final String? coverageDescription;
  final String? accessUrl;
  final String? documentationUrl;
  final String? licenseUrl;
  final String? licenseSummary;
  final bool? structuredInteractions;
  final String status;
  final String? datasetVersion;
  final DateTime? dataUpdatedAt;
  final DateTime? checkedAt;
  final String? errorCode;

  factory InteractionProviderStatus.fromJson(Map<String, dynamic> json) =>
      InteractionProviderStatus(
        providerKey: json['provider_key'] as String?,
        name: json['provider_name'] as String? ?? '',
        datasetName: json['dataset_name'] as String?,
        role: json['role'] as String?,
        jurisdiction: json['jurisdiction'] as String?,
        coverageDescription: json['coverage_description'] as String?,
        accessUrl: json['access_url'] as String?,
        documentationUrl: json['documentation_url'] as String?,
        licenseUrl: json['license_url'] as String?,
        licenseSummary: json['license_summary'] as String?,
        structuredInteractions: json['structured_interactions'] as bool?,
        status: json['status'] as String? ?? 'unavailable',
        datasetVersion: json['dataset_version'] as String?,
        dataUpdatedAt: _dateTimeOrNull(json['data_updated_at']),
        checkedAt: _dateTimeOrNull(json['checked_at']),
        errorCode: json['error_code'] as String?,
      );
}

class DrugInteractionFinding {
  const DrugInteractionFinding({
    required this.providerKey,
    required this.datasetVersion,
    required this.providerRecordId,
    required this.ingredientA,
    required this.ingredientB,
    required this.sourceReferenceUrl,
    this.severity,
    this.description,
    this.sourceLocator,
  });

  final String providerKey;
  final String datasetVersion;
  final String providerRecordId;
  final IdentityIngredientReference ingredientA;
  final IdentityIngredientReference ingredientB;
  final String? severity;
  final String? description;
  final String sourceReferenceUrl;
  final String? sourceLocator;

  factory DrugInteractionFinding.fromJson(Map<String, dynamic> json) =>
      DrugInteractionFinding(
        providerKey: json['provider_key'] as String,
        datasetVersion: json['dataset_version'] as String,
        providerRecordId: json['provider_record_id'] as String,
        ingredientA: IdentityIngredientReference.fromJson(
          json['ingredient_a'] as Map<String, dynamic>,
        ),
        ingredientB: IdentityIngredientReference.fromJson(
          json['ingredient_b'] as Map<String, dynamic>,
        ),
        severity: json['severity'] as String?,
        description: json['description'] as String?,
        sourceReferenceUrl: json['source_reference_url'] as String,
        sourceLocator: json['source_locator'] as String?,
      );
}

class IdentityIngredientReference {
  const IdentityIngredientReference({
    required this.providerIdentifier,
    required this.canonicalName,
    required this.termType,
  });

  final String providerIdentifier;
  final String canonicalName;
  final String termType;

  factory IdentityIngredientReference.fromJson(Map<String, dynamic> json) =>
      IdentityIngredientReference(
        providerIdentifier: json['provider_identifier'] as String,
        canonicalName: json['canonical_name'] as String,
        termType: json['term_type'] as String,
      );
}

class SafetyCheckResult {
  const SafetyCheckResult({
    required this.check,
    required this.status,
    required this.message,
  });

  final String check;
  final String status;
  final String message;

  factory SafetyCheckResult.fromJson(Map<String, dynamic> json) =>
      SafetyCheckResult(
        check: json['check'] as String,
        status: json['status'] as String,
        message: json['message'] as String,
      );
}

class UnavailableCheck {
  const UnavailableCheck({
    required this.check,
    required this.reason,
    this.errorCode,
  });

  final String check;
  final String reason;
  final String? errorCode;

  factory UnavailableCheck.fromJson(Map<String, dynamic> json) =>
      UnavailableCheck(
        check: json['check'] as String,
        reason: json['reason'] as String,
        errorCode: json['error_code'] as String?,
      );
}

DateTime? _dateTimeOrNull(dynamic value) =>
    value is String ? DateTime.tryParse(value) : null;

List<T> _parseList<T>(dynamic value, T Function(Map<String, dynamic>) parse) =>
    (value as List<dynamic>? ?? [])
        .map((item) => parse(item as Map<String, dynamic>))
        .toList();
