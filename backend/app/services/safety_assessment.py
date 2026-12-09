from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timezone
import re

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import (
    Allergy,
    Medication,
    MedicationIdentity,
    MedicationIdentityIngredient,
    MedicationIdentityResolution,
)
from app.schemas.drug_safety import (
    AllergyConflictFinding,
    DuplicateIngredientFinding,
    MedicationSafetyAssessmentResponse,
    SafetyCheckResult,
    SafetyCheckUnavailable,
    SafetyIngredientProvenance,
    SafetyMedicationReference,
    UnresolvedAllergyMapping,
    UnresolvedMedicationIdentity,
)
from app.services.drug_data_providers import MedicationIdentityProvider
from app.services.drug_safety import DrugSafetyService

_INCOMPLETE_MESSAGE = (
    "This assessment is not a safety clearance. Missing or unmatched information "
    "does not establish that a medication is safe; consult a qualified pharmacist "
    "or healthcare professional before making medication changes."
)
_STRENGTH_PATTERN = re.compile(
    r"\d+(?:\.\d+)?\s*(?:mcg|ug|mg|g|kg|ml|l|meq|mmol|units?|%)",
    re.IGNORECASE,
)


@dataclass(frozen=True)
class _MedicationIngredients:
    medication: Medication
    identity: MedicationIdentity
    ingredients: tuple[MedicationIdentity, ...]


class MedicationSafetyAssessmentService:
    def __init__(
        self,
        identity_provider: MedicationIdentityProvider,
        drug_safety_service: DrugSafetyService,
    ) -> None:
        self._identity_provider = identity_provider
        self._drug_safety_service = drug_safety_service

    async def assess(self, db: Session) -> MedicationSafetyAssessmentResponse:
        medications = db.scalars(
            select(Medication)
            .where(Medication.status == "active")
            .order_by(Medication.id)
        ).all()
        allergies = db.scalars(select(Allergy).order_by(Allergy.id)).all()
        resolutions = db.scalars(
            select(MedicationIdentityResolution).where(
                MedicationIdentityResolution.medication_id.in_(
                    [medication.id for medication in medications]
                )
            )
        ).all()
        resolution_by_medication = {
            resolution.medication_id: resolution for resolution in resolutions
        }

        unresolved_medications: list[UnresolvedMedicationIdentity] = []
        resolved_medications: list[_MedicationIngredients] = []
        ingredient_by_identifier: dict[str, MedicationIdentity] = {}
        for medication in medications:
            resolution = resolution_by_medication.get(medication.id)
            result = self._resolve_saved_identity(db, medication, resolution)
            if isinstance(result, UnresolvedMedicationIdentity):
                unresolved_medications.append(result)
                continue
            resolved_medications.append(result)
            for ingredient in result.ingredients:
                ingredient_by_identifier.setdefault(
                    ingredient.provider_identifier,
                    ingredient,
                )

        duplicate_findings = _find_duplicate_ingredients(resolved_medications)
        (
            allergy_findings,
            unresolved_allergies,
            resolved_allergy_count,
        ) = await self._assess_allergies(
            db,
            allergies,
            resolved_medications,
            ingredient_by_identifier,
        )

        provider_status = await self._drug_safety_service.provider_status(db)
        interaction_provider_status = [
            provider
            for provider in provider_status.providers
            if provider.role == "interactions"
        ]
        (
            interaction_status,
            interaction_findings,
            interaction_error,
        ) = await self._assess_interactions(
            db,
            resolved_medications,
            unresolved_medications,
        )
        if interaction_status == "unavailable":
            interaction_error = next(
                (
                    provider.error_code
                    for provider in interaction_provider_status
                    if provider.status == "unavailable" and provider.error_code
                ),
                interaction_error,
            )

        check_results = _check_results(
            active_medication_count=len(medications),
            resolved_medication_count=len(resolved_medications),
            unresolved_medication_count=len(unresolved_medications),
            allergy_count=len(allergies),
            resolved_allergy_count=resolved_allergy_count,
            unresolved_allergy_count=len(unresolved_allergies),
            interaction_status=interaction_status,
        )
        checks_performed = [
            result.check
            for result in check_results
            if result.status in {"performed", "partial"}
        ]
        checks_unavailable = [
            SafetyCheckUnavailable(
                check=result.check,
                reason=result.message,
                error_code=(
                    interaction_error
                    if result.check == "drug_drug_interaction_check"
                    else None
                ),
            )
            for result in check_results
            if result.status == "unavailable"
        ]
        if not checks_performed:
            assessment_status = "unavailable"
        elif (
            not checks_unavailable
            and not unresolved_medications
            and not unresolved_allergies
            and all(result.status == "performed" for result in check_results)
            and interaction_status == "no_verified_record"
        ):
            assessment_status = "completed"
        else:
            assessment_status = "partially_completed"

        return MedicationSafetyAssessmentResponse(
            assessment_timestamp=datetime.now(timezone.utc),
            assessment_status=assessment_status,
            assessment_message=_INCOMPLETE_MESSAGE,
            active_medication_count=len(medications),
            duplicate_ingredient_findings=duplicate_findings,
            allergy_conflict_findings=allergy_findings,
            unresolved_medication_identities=unresolved_medications,
            unresolved_allergy_mappings=unresolved_allergies,
            interaction_status=interaction_status,
            interaction_provider_status=interaction_provider_status,
            interaction_findings=interaction_findings,
            checks_performed=checks_performed,
            checks_unavailable=checks_unavailable,
            check_results=check_results,
        )

    def _resolve_saved_identity(
        self,
        db: Session,
        medication: Medication,
        resolution: MedicationIdentityResolution | None,
    ) -> _MedicationIngredients | UnresolvedMedicationIdentity:
        reference = _medication_reference(medication)
        if resolution is None:
            return UnresolvedMedicationIdentity(
                medication=reference,
                status="not_attempted",
                reason_code="identity_resolution_not_attempted",
            )
        if resolution.status != "resolved" or resolution.identity_id is None:
            return UnresolvedMedicationIdentity(
                medication=reference,
                status=resolution.status,
                reason_code=(resolution.reason_code or f"identity_{resolution.status}"),
            )
        if (
            resolution.provider_key != "rxnorm"
            or resolution.original_medicine_name != medication.medicine_name
        ):
            return UnresolvedMedicationIdentity(
                medication=reference,
                status="stale",
                reason_code="identity_resolution_does_not_match_current_record",
            )

        identity = db.get(MedicationIdentity, resolution.identity_id)
        if identity is None or identity.provider_key != "rxnorm":
            return UnresolvedMedicationIdentity(
                medication=reference,
                status="stale",
                reason_code="normalized_identity_missing_or_invalid",
            )
        if medication.strength and (
            not identity.strength
            or _strength_tokens(medication.strength)
            != _strength_tokens(identity.strength)
        ):
            return UnresolvedMedicationIdentity(
                medication=reference,
                status="stale",
                reason_code="identity_strength_does_not_match_current_record",
            )
        if identity.term_type == "IN":
            ingredients = [identity]
        else:
            ingredients = db.scalars(
                select(MedicationIdentity)
                .join(
                    MedicationIdentityIngredient,
                    MedicationIdentityIngredient.ingredient_identity_id
                    == MedicationIdentity.id,
                )
                .where(
                    MedicationIdentityIngredient.identity_id == identity.id,
                    MedicationIdentity.provider_key == "rxnorm",
                    MedicationIdentity.term_type == "IN",
                )
                .order_by(MedicationIdentity.provider_identifier)
            ).all()
        if not ingredients:
            return UnresolvedMedicationIdentity(
                medication=reference,
                status="stale",
                reason_code="verified_ingredient_mapping_missing",
            )
        return _MedicationIngredients(
            medication=medication,
            identity=identity,
            ingredients=tuple(ingredients),
        )

    async def _assess_allergies(
        self,
        db: Session,
        allergies: list[Allergy],
        medications: list[_MedicationIngredients],
        ingredient_by_identifier: dict[str, MedicationIdentity],
    ) -> tuple[
        list[AllergyConflictFinding],
        list[UnresolvedAllergyMapping],
        int,
    ]:
        findings: list[AllergyConflictFinding] = []
        unresolved: list[UnresolvedAllergyMapping] = []
        resolved_count = 0
        for allergy in allergies:
            result = await self._identity_provider.lookup_ingredient(name=allergy.name)
            identity = result.identity
            if result.status != "resolved" or identity is None:
                unresolved.append(
                    UnresolvedAllergyMapping(
                        allergy_id=allergy.id,
                        original_description=allergy.name,
                        status=result.status,
                        reason_code=(
                            result.reason_code or f"allergy_ingredient_{result.status}"
                        ),
                    )
                )
                continue
            if identity.term_type != "IN":
                unresolved.append(
                    UnresolvedAllergyMapping(
                        allergy_id=allergy.id,
                        original_description=allergy.name,
                        status="unresolved",
                        reason_code="allergy_identity_is_not_an_ingredient",
                    )
                )
                continue

            resolved_count += 1
            matched_ingredient = ingredient_by_identifier.get(
                identity.provider_identifier
            )
            if matched_ingredient is None:
                continue
            ingredient = _ingredient_provenance(matched_ingredient)
            for medication in medications:
                if any(
                    item.provider_identifier == identity.provider_identifier
                    for item in medication.ingredients
                ):
                    findings.append(
                        AllergyConflictFinding(
                            allergy_id=allergy.id,
                            original_description=allergy.name,
                            reaction=allergy.reaction,
                            medication=_medication_reference(medication.medication),
                            ingredient=ingredient,
                            message=(
                                "The recorded allergy and medication share an exact "
                                "RxNorm ingredient identifier. Consult a qualified "
                                "healthcare professional before making medication "
                                "changes."
                            ),
                        )
                    )
        return findings, unresolved, resolved_count

    async def _assess_interactions(
        self,
        db: Session,
        resolved_medications: list[_MedicationIngredients],
        unresolved_medications: list[UnresolvedMedicationIdentity],
    ) -> tuple[str, list | None, str | None]:
        if unresolved_medications:
            return "unresolved", None, "unresolved_medication_identity"

        lookup = await self._drug_safety_service.lookup_interactions(
            db,
            [
                medication.identity.provider_identifier
                for medication in resolved_medications
            ],
        )
        if lookup.status == "unavailable":
            return "unavailable", None, lookup.provider_error_code
        if lookup.status == "unresolved":
            return "unresolved", None, "interaction_identity_unresolved"
        if lookup.status == "records_found":
            return "records_found", lookup.matches, None
        return "no_verified_record", lookup.matches, None


def _find_duplicate_ingredients(
    medications: list[_MedicationIngredients],
) -> list[DuplicateIngredientFinding]:
    sources: dict[str, dict[int, _MedicationIngredients]] = {}
    ingredient_by_identifier: dict[str, MedicationIdentity] = {}
    for medication in medications:
        for ingredient in medication.ingredients:
            identifier = ingredient.provider_identifier
            ingredient_by_identifier.setdefault(identifier, ingredient)
            sources.setdefault(identifier, {})[medication.medication.id] = medication

    findings: list[DuplicateIngredientFinding] = []
    for identifier, matching_medications in sorted(sources.items()):
        if len(matching_medications) < 2:
            continue
        findings.append(
            DuplicateIngredientFinding(
                ingredient=_ingredient_provenance(ingredient_by_identifier[identifier]),
                medications=[
                    _medication_reference(item.medication)
                    for item in matching_medications.values()
                ],
                message=(
                    "The same normalized active ingredient appears in multiple "
                    "active medication records. This is a concern for professional "
                    "review; strength differences do not establish that combining "
                    "the records is appropriate."
                ),
            )
        )
    return findings


def _check_results(
    *,
    active_medication_count: int,
    resolved_medication_count: int,
    unresolved_medication_count: int,
    allergy_count: int,
    resolved_allergy_count: int,
    unresolved_allergy_count: int,
    interaction_status: str,
) -> list[SafetyCheckResult]:
    if unresolved_medication_count and not resolved_medication_count:
        duplicate_status = "unavailable"
        duplicate_message = (
            "No active medication has a usable confirmed ingredient mapping."
        )
    elif unresolved_medication_count:
        duplicate_status = "partial"
        duplicate_message = (
            "Duplicate screening used confirmed identities only; one or more active "
            "medication identities remain unresolved."
        )
    else:
        duplicate_status = "performed"
        duplicate_message = (
            "Duplicate screening used confirmed RxNorm ingredient identifiers."
            if active_medication_count
            else "No active medication records were present to compare."
        )

    if unresolved_allergy_count and not resolved_allergy_count:
        allergy_status = "unavailable"
        allergy_message = (
            "No recorded allergy could be mapped to an exact RxNorm ingredient."
        )
    elif unresolved_allergy_count:
        allergy_status = "partial"
        allergy_message = (
            "Only allergies with exact RxNorm ingredient mappings were compared; "
            "one or more allergy mappings remain unresolved."
        )
    else:
        allergy_status = "performed"
        allergy_message = (
            "Allergy screening used exact RxNorm ingredient identifiers."
            if allergy_count
            else "No recorded allergies were present to compare."
        )

    if interaction_status == "records_found":
        interaction_check_status = "partial"
        interaction_message = (
            "Provider-sourced interaction records were found, but dataset coverage "
            "is not complete and the results are not a safety clearance."
        )
    elif interaction_status == "no_verified_record":
        interaction_check_status = "partial"
        interaction_message = (
            "The enabled provider returned no matching record; its coverage is "
            "incomplete, so absence of a record is not evidence of safety."
        )
    elif interaction_status == "unresolved":
        interaction_check_status = "unavailable"
        interaction_message = (
            "Interaction checking could not include all current medications because "
            "at least one medication identity is unresolved."
        )
    else:
        interaction_check_status = "unavailable"
        interaction_message = (
            "Drug-drug interaction checking is unavailable because no verified "
            "interaction dataset is available."
        )

    return [
        SafetyCheckResult(
            check="duplicate_ingredient_detection",
            status=duplicate_status,
            message=duplicate_message,
        ),
        SafetyCheckResult(
            check="allergy_conflict_detection",
            status=allergy_status,
            message=allergy_message,
        ),
        SafetyCheckResult(
            check="drug_drug_interaction_check",
            status=interaction_check_status,
            message=interaction_message,
        ),
    ]


def _medication_reference(medication: Medication) -> SafetyMedicationReference:
    return SafetyMedicationReference(
        medication_id=medication.id,
        medicine_name=medication.medicine_name,
        strength=medication.strength,
    )


def _ingredient_provenance(
    ingredient: MedicationIdentity,
) -> SafetyIngredientProvenance:
    return SafetyIngredientProvenance(
        provider_key=ingredient.provider_key,
        provider_identifier=ingredient.provider_identifier,
        canonical_name=ingredient.canonical_name,
        source_url=ingredient.source_url,
        provider_version=ingredient.provider_version,
    )


def _strength_tokens(value: str) -> tuple[str, ...]:
    return tuple(
        re.sub(r"\s+", "", match.group(0)).casefold()
        for match in _STRENGTH_PATTERN.finditer(value)
    )
