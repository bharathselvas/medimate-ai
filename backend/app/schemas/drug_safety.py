from datetime import datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field

IdentityStatus = Literal["resolved", "ambiguous", "unresolved", "unavailable"]


class IdentityIngredientReference(BaseModel):
    provider_identifier: str
    canonical_name: str
    term_type: str


class MedicationIdentityReference(BaseModel):
    provider_key: str
    provider_identifier: str
    canonical_name: str
    term_type: str
    brand_name: str | None = None
    generic_name: str | None = None
    strength: str | None = None
    dosage_form: str | None = None
    route: str | None = None
    source_url: str
    provider_version: str | None = None
    ingredients: list[IdentityIngredientReference] = Field(default_factory=list)


class MedicationIdentityLookupResponse(BaseModel):
    original_medicine_name: str
    status: IdentityStatus
    identity: MedicationIdentityReference | None = None
    candidates: list[MedicationIdentityReference] = Field(default_factory=list)
    provider_version: str | None = None
    reason_code: str | None = None
    message: str


class MedicationIdentityResolutionResponse(BaseModel):
    medication_id: int
    original_medicine_name: str
    status: IdentityStatus | Literal["not_attempted"]
    identity: MedicationIdentityReference | None = None
    candidates: list[MedicationIdentityReference] = Field(default_factory=list)
    provider_version: str | None = None
    reason_code: str | None = None
    resolved_at: datetime | None = None
    message: str


class MedicationIdentityResolveRequest(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True, extra="forbid")

    dosage_form: str | None = Field(default=None, max_length=100)


class DrugProviderStatus(BaseModel):
    provider_key: str | None
    provider_name: str
    dataset_name: str | None
    role: Literal["terminology", "interactions"]
    jurisdiction: str | None
    coverage_description: str
    access_url: str | None
    documentation_url: str | None
    license_url: str | None
    license_summary: str
    structured_interactions: bool
    status: Literal["available", "unavailable"]
    dataset_version: str | None = None
    data_updated_at: datetime | None = None
    checked_at: datetime | None = None
    error_code: str | None = None


class DrugSafetyProviderStatusResponse(BaseModel):
    providers: list[DrugProviderStatus]
    interaction_checking_enabled: bool
    interaction_status: Literal["available", "unavailable"]


class DrugInteractionReference(BaseModel):
    provider_key: str
    dataset_version: str
    provider_record_id: str
    ingredient_a: IdentityIngredientReference
    ingredient_b: IdentityIngredientReference
    severity: str | None = None
    description: str | None = None
    source_reference_url: str
    source_locator: str | None = None


class DrugInteractionLookupResponse(BaseModel):
    requested_rxnorm_ids: list[str]
    unresolved_rxnorm_ids: list[str] = Field(default_factory=list)
    duplicate_ingredient_ids: list[str] = Field(default_factory=list)
    status: Literal[
        "records_found",
        "no_verified_record",
        "unavailable",
        "unresolved",
    ]
    interaction_provider_available: bool
    coverage_complete: bool = False
    provider_error_code: str | None = None
    matches: list[DrugInteractionReference] = Field(default_factory=list)
    message: str


class MedicationIdentityLookupQuery(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True, extra="forbid")

    name: str = Field(min_length=1, max_length=200)
    strength: str | None = Field(default=None, max_length=200)
    dosage_form: str | None = Field(default=None, max_length=100)
    route: str | None = Field(default=None, max_length=100)


SafetyAssessmentStatus = Literal[
    "completed",
    "partially_completed",
    "unavailable",
]
SafetyCheckName = Literal[
    "duplicate_ingredient_detection",
    "allergy_conflict_detection",
    "drug_drug_interaction_check",
]


class SafetyMedicationReference(BaseModel):
    medication_id: int
    medicine_name: str
    strength: str | None = None


class SafetyIngredientProvenance(BaseModel):
    provider_key: str
    provider_identifier: str
    canonical_name: str
    source_url: str
    provider_version: str | None = None


class DuplicateIngredientFinding(BaseModel):
    finding_type: Literal["duplicate_active_ingredient"] = "duplicate_active_ingredient"
    ingredient: SafetyIngredientProvenance
    medications: list[SafetyMedicationReference]
    message: str


class AllergyConflictFinding(BaseModel):
    finding_type: Literal[
        "verified_ingredient_allergy_match"
    ] = "verified_ingredient_allergy_match"
    allergy_id: int
    original_description: str
    reaction: str | None = None
    medication: SafetyMedicationReference
    ingredient: SafetyIngredientProvenance
    message: str


class UnresolvedMedicationIdentity(BaseModel):
    medication: SafetyMedicationReference
    status: IdentityStatus | Literal["not_attempted", "stale"]
    reason_code: str


class UnresolvedAllergyMapping(BaseModel):
    allergy_id: int
    original_description: str
    status: IdentityStatus
    reason_code: str


class SafetyCheckResult(BaseModel):
    check: SafetyCheckName
    status: Literal["performed", "partial", "unavailable"]
    message: str


class SafetyCheckUnavailable(BaseModel):
    check: SafetyCheckName
    reason: str
    error_code: str | None = None


class MedicationSafetyAssessmentResponse(BaseModel):
    assessment_timestamp: datetime
    assessment_status: SafetyAssessmentStatus
    assessment_message: str
    active_medication_count: int
    duplicate_ingredient_findings: list[DuplicateIngredientFinding]
    allergy_conflict_findings: list[AllergyConflictFinding]
    unresolved_medication_identities: list[UnresolvedMedicationIdentity]
    unresolved_allergy_mappings: list[UnresolvedAllergyMapping]
    interaction_status: Literal[
        "records_found",
        "no_verified_record",
        "unavailable",
        "unresolved",
    ]
    interaction_provider_status: list[DrugProviderStatus]
    interaction_findings: list[DrugInteractionReference] | None = None
    checks_performed: list[SafetyCheckName]
    checks_unavailable: list[SafetyCheckUnavailable]
    check_results: list[SafetyCheckResult]
