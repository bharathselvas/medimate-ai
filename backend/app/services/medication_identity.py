from __future__ import annotations

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.database.types import utc_now
from app.models import (
    Medication,
    MedicationIdentity,
    MedicationIdentityIngredient,
    MedicationIdentityResolution,
)
from app.schemas.drug_safety import (
    MedicationIdentityLookupResponse,
    MedicationIdentityReference,
    MedicationIdentityResolutionResponse,
)
from app.services.drug_data_providers import (
    IdentityLookupResult,
    IngredientIdentity,
    MedicationIdentityProvider,
    NormalizedIdentity,
)
from app.services.errors import NotFoundError


_REASON_MESSAGES = {
    "empty_medication_name": "A medication name is required for normalization.",
    "identity_requires_more_specific_product_details": (
        "RxNorm returned multiple or insufficiently specific candidates. "
        "Add exact strength, dosage form, or route details and try again."
    ),
    "no_rxnorm_match": "No RxNorm identity matched the recorded name.",
    "provider_ingredient_mapping_missing": (
        "RxNorm did not return an ingredient mapping for this product."
    ),
    "terminology_provider_unavailable": (
        "The terminology provider is unavailable; identity remains unresolved."
    ),
}


class MedicationIdentityService:
    def __init__(self, provider: MedicationIdentityProvider) -> None:
        self._provider = provider

    async def lookup(
        self,
        *,
        name: str,
        strength: str | None = None,
        dosage_form: str | None = None,
        route: str | None = None,
    ) -> MedicationIdentityLookupResponse:
        result = await self._provider.lookup_medication(
            name=name,
            strength=strength,
            dosage_form=dosage_form,
            route=route,
        )
        return _lookup_response(name, result)

    async def resolve_medication_record(
        self,
        db: Session,
        medication_id: int,
        *,
        dosage_form: str | None = None,
    ) -> MedicationIdentityResolutionResponse:
        medication = db.get(Medication, medication_id)
        if medication is None:
            raise NotFoundError("Medication not found")

        result = await self._provider.lookup_medication(
            name=medication.medicine_name,
            strength=medication.strength,
            dosage_form=dosage_form,
            route=medication.route,
        )
        candidate_references = [
            _identity_reference(candidate) for candidate in result.candidates
        ]
        identity_reference = (
            _identity_reference(result.identity) if result.identity else None
        )
        identity_row = (
            _upsert_identity(db, result.identity) if result.identity else None
        )

        resolution = db.scalar(
            select(MedicationIdentityResolution).where(
                MedicationIdentityResolution.medication_id == medication.id
            )
        )
        if resolution is None:
            resolution = MedicationIdentityResolution(
                medication_id=medication.id,
                provider_key=self._provider.metadata.provider_key or "unknown",
                status=result.status,
                original_medicine_name=medication.medicine_name,
                candidate_identities=[
                    candidate.model_dump(mode="json")
                    for candidate in candidate_references
                ],
                provider_version=result.provider_version,
                reason_code=result.reason_code,
                identity_id=identity_row.id if identity_row else None,
            )
            db.add(resolution)
        else:
            resolution.provider_key = self._provider.metadata.provider_key or "unknown"
            resolution.status = result.status
            resolution.original_medicine_name = medication.medicine_name
            resolution.candidate_identities = [
                candidate.model_dump(mode="json") for candidate in candidate_references
            ]
            resolution.provider_version = result.provider_version
            resolution.reason_code = result.reason_code
            resolution.identity_id = identity_row.id if identity_row else None
        db.commit()
        db.refresh(resolution)
        return MedicationIdentityResolutionResponse(
            medication_id=medication.id,
            original_medicine_name=medication.medicine_name,
            status=result.status,
            identity=identity_reference,
            candidates=candidate_references,
            provider_version=result.provider_version,
            reason_code=result.reason_code,
            resolved_at=resolution.resolved_at,
            message=_resolution_message(
                resolution.status,
                identity_reference,
                resolution.reason_code,
            ),
        )

    def get_saved_resolution(
        self,
        db: Session,
        medication_id: int,
    ) -> MedicationIdentityResolutionResponse:
        medication = db.get(Medication, medication_id)
        if medication is None:
            raise NotFoundError("Medication not found")
        resolution = db.scalar(
            select(MedicationIdentityResolution).where(
                MedicationIdentityResolution.medication_id == medication.id
            )
        )
        if resolution is None:
            return MedicationIdentityResolutionResponse(
                medication_id=medication.id,
                original_medicine_name=medication.medicine_name,
                status="not_attempted",
                message="No identity normalization has been attempted.",
            )

        identity = (
            _stored_identity_reference(db, resolution.identity_id)
            if resolution.identity_id is not None
            else None
        )
        candidates = [
            MedicationIdentityReference.model_validate(candidate)
            for candidate in resolution.candidate_identities
        ]
        return MedicationIdentityResolutionResponse(
            medication_id=medication.id,
            original_medicine_name=resolution.original_medicine_name,
            status=resolution.status,
            identity=identity,
            candidates=candidates,
            provider_version=resolution.provider_version,
            reason_code=resolution.reason_code,
            resolved_at=resolution.resolved_at,
            message=_resolution_message(
                resolution.status,
                identity,
                resolution.reason_code,
            ),
        )


def _lookup_response(
    original_name: str,
    result: IdentityLookupResult,
) -> MedicationIdentityLookupResponse:
    return MedicationIdentityLookupResponse(
        original_medicine_name=original_name,
        status=result.status,
        identity=_identity_reference(result.identity) if result.identity else None,
        candidates=[_identity_reference(candidate) for candidate in result.candidates],
        provider_version=result.provider_version,
        reason_code=result.reason_code,
        message=_result_message(result),
    )


def _result_message(result: IdentityLookupResult) -> str:
    if result.status == "resolved" and result.identity is not None:
        if result.identity.term_type == "IN":
            return (
                "The exact ingredient term was normalized. The source medication's "
                "product, strength, and dosage form may still be unknown."
            )
        return (
            "A unique RxNorm product identity matched the supplied details. "
            "Normalization is not an interaction or safety assessment."
        )
    return _REASON_MESSAGES.get(
        result.reason_code or "",
        "Medication identity could not be resolved; do not treat it as interaction-free.",
    )


def _resolution_message(
    status: str,
    identity: MedicationIdentityReference | None,
    reason_code: str | None,
) -> str:
    if status == "resolved" and identity is not None:
        if identity.term_type == "IN":
            return (
                "The exact ingredient term was normalized. The source medication's "
                "product, strength, and dosage form may still be unknown."
            )
        return (
            "A unique RxNorm product identity matched the recorded details. "
            "Normalization is not an interaction or safety assessment."
        )
    return _REASON_MESSAGES.get(
        reason_code or "",
        "Medication identity could not be resolved; do not treat it as interaction-free.",
    )


def _identity_reference(
    identity: NormalizedIdentity,
) -> MedicationIdentityReference:
    return MedicationIdentityReference(
        provider_key="rxnorm",
        provider_identifier=identity.provider_identifier,
        canonical_name=identity.canonical_name,
        term_type=identity.term_type,
        brand_name=identity.brand_name,
        generic_name=identity.generic_name,
        strength=identity.strength,
        dosage_form=identity.dosage_form,
        route=identity.route,
        source_url=identity.source_url,
        provider_version=identity.provider_version,
        ingredients=[
            {
                "provider_identifier": ingredient.provider_identifier,
                "canonical_name": ingredient.canonical_name,
                "term_type": ingredient.term_type,
            }
            for ingredient in identity.ingredients
        ],
    )


def _upsert_identity(
    db: Session,
    identity: NormalizedIdentity,
) -> MedicationIdentity:
    row = db.scalar(
        select(MedicationIdentity).where(
            MedicationIdentity.provider_key == "rxnorm",
            MedicationIdentity.provider_identifier == identity.provider_identifier,
        )
    )
    if row is None:
        row = MedicationIdentity(
            provider_key="rxnorm",
            provider_identifier=identity.provider_identifier,
            canonical_name=identity.canonical_name,
            term_type=identity.term_type,
            source_url=identity.source_url,
            observed_at=utc_now(),
        )
        db.add(row)
        db.flush()

    row.canonical_name = identity.canonical_name
    row.term_type = identity.term_type
    row.brand_name = identity.brand_name
    row.generic_name = identity.generic_name
    row.strength = identity.strength
    row.dosage_form = identity.dosage_form
    row.route = identity.route
    row.source_url = identity.source_url
    row.provider_version = identity.provider_version
    row.observed_at = utc_now()

    ingredient_rows = [
        _upsert_ingredient(db, identity, ingredient)
        for ingredient in identity.ingredients
    ]
    db.flush()
    existing_mappings = db.scalars(
        select(MedicationIdentityIngredient).where(
            MedicationIdentityIngredient.identity_id == row.id
        )
    ).all()
    current_ids = {ingredient.id for ingredient in ingredient_rows}
    for mapping in existing_mappings:
        if mapping.ingredient_identity_id not in current_ids:
            db.delete(mapping)
    existing_ids = {mapping.ingredient_identity_id for mapping in existing_mappings}
    for ingredient in ingredient_rows:
        if ingredient.id not in existing_ids:
            db.add(
                MedicationIdentityIngredient(
                    identity_id=row.id,
                    ingredient_identity_id=ingredient.id,
                )
            )
    db.flush()
    return row


def _upsert_ingredient(
    db: Session,
    product: NormalizedIdentity,
    ingredient: IngredientIdentity,
) -> MedicationIdentity:
    row = db.scalar(
        select(MedicationIdentity).where(
            MedicationIdentity.provider_key == "rxnorm",
            MedicationIdentity.provider_identifier == ingredient.provider_identifier,
        )
    )
    if row is None:
        row = MedicationIdentity(
            provider_key="rxnorm",
            provider_identifier=ingredient.provider_identifier,
            canonical_name=ingredient.canonical_name,
            term_type=ingredient.term_type,
            source_url=(
                f"{product.source_url.partition('/rxcui/')[0]}/rxcui/"
                f"{ingredient.provider_identifier}/properties.json"
            ),
            provider_version=product.provider_version,
            observed_at=utc_now(),
        )
        db.add(row)
        db.flush()
    else:
        row.canonical_name = ingredient.canonical_name
        row.term_type = ingredient.term_type
        row.provider_version = product.provider_version
        row.observed_at = utc_now()
    return row


def _stored_identity_reference(
    db: Session,
    identity_id: int,
) -> MedicationIdentityReference | None:
    identity = db.get(MedicationIdentity, identity_id)
    if identity is None:
        return None
    ingredients = db.scalars(
        select(MedicationIdentity)
        .join(
            MedicationIdentityIngredient,
            MedicationIdentityIngredient.ingredient_identity_id
            == MedicationIdentity.id,
        )
        .where(MedicationIdentityIngredient.identity_id == identity.id)
        .order_by(MedicationIdentity.canonical_name)
    ).all()
    if identity.term_type == "IN" and not ingredients:
        ingredients = [identity]
    return MedicationIdentityReference(
        provider_key=identity.provider_key,
        provider_identifier=identity.provider_identifier,
        canonical_name=identity.canonical_name,
        term_type=identity.term_type,
        brand_name=identity.brand_name,
        generic_name=identity.generic_name,
        strength=identity.strength,
        dosage_form=identity.dosage_form,
        route=identity.route,
        source_url=identity.source_url,
        provider_version=identity.provider_version,
        ingredients=[
            {
                "provider_identifier": item.provider_identifier,
                "canonical_name": item.canonical_name,
                "term_type": item.term_type,
            }
            for item in ingredients
        ],
    )
