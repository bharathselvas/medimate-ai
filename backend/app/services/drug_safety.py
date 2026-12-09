from __future__ import annotations

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import (
    DrugDataProvider,
    MedicationIdentity,
    MedicationIdentityIngredient,
)
from app.schemas.drug_safety import (
    DrugInteractionLookupResponse,
    DrugInteractionReference,
    DrugProviderStatus,
    DrugSafetyProviderStatusResponse,
    IdentityIngredientReference,
)
from app.services.drug_data_providers import (
    InteractionDataProvider,
    MedicationIdentityProvider,
)


_NO_PROVIDER_MESSAGE = (
    "No verified structured interaction dataset is available. Missing data is "
    "not evidence that the medication combination is safe."
)


class DrugSafetyService:
    def __init__(
        self,
        identity_provider: MedicationIdentityProvider,
        interaction_provider: InteractionDataProvider,
    ) -> None:
        self._identity_provider = identity_provider
        self._interaction_provider = interaction_provider

    async def provider_status(
        self,
        db: Session,
    ) -> DrugSafetyProviderStatusResponse:
        identity_status = await self._identity_provider.get_status()
        interaction_status = await self._interaction_provider.get_status(db)
        provider_statuses = [
            _provider_status_response(identity_status),
        ]
        configured_interaction_providers = db.scalars(
            select(DrugDataProvider).where(
                DrugDataProvider.structured_interactions.is_(True)
            )
        ).all()
        if configured_interaction_providers:
            for provider in configured_interaction_providers:
                available = (
                    provider.enabled
                    and provider.availability_status == "available"
                    and provider.dataset_version is not None
                )
                provider_statuses.append(
                    DrugProviderStatus(
                        provider_key=provider.provider_key,
                        provider_name=provider.provider_name,
                        dataset_name=provider.dataset_name,
                        role="interactions",
                        jurisdiction=provider.jurisdiction,
                        coverage_description=provider.coverage_description,
                        access_url=provider.access_url,
                        documentation_url=provider.access_url,
                        license_url=provider.license_url,
                        license_summary=provider.license_summary,
                        structured_interactions=True,
                        status="available" if available else "unavailable",
                        dataset_version=provider.dataset_version,
                        data_updated_at=provider.data_updated_at,
                        checked_at=provider.checked_at,
                        error_code=(
                            provider.safe_error_code if not available else None
                        ),
                    )
                )
        else:
            provider_statuses.append(_provider_status_response(interaction_status))
        enabled = interaction_status.status == "available"
        return DrugSafetyProviderStatusResponse(
            providers=provider_statuses,
            interaction_checking_enabled=enabled,
            interaction_status=interaction_status.status,
        )

    async def lookup_interactions(
        self,
        db: Session,
        rxnorm_ids: list[str],
    ) -> DrugInteractionLookupResponse:
        unique_ids = list(dict.fromkeys(rxnorm_ids))
        identities = db.scalars(
            select(MedicationIdentity).where(
                MedicationIdentity.provider_key == "rxnorm",
                MedicationIdentity.provider_identifier.in_(unique_ids),
            )
        ).all()
        identity_by_identifier = {
            identity.provider_identifier: identity for identity in identities
        }
        unresolved = [
            identifier
            for identifier in unique_ids
            if identifier not in identity_by_identifier
        ]

        ingredient_identity_by_id: dict[int, MedicationIdentity] = {}
        ingredients_by_requested_id: dict[str, set[int]] = {}
        for index, identifier in enumerate(rxnorm_ids):
            identity = identity_by_identifier.get(identifier)
            if identity is None:
                continue
            if identity.term_type == "IN":
                ingredient_rows = [identity]
            else:
                ingredient_rows = db.scalars(
                    select(MedicationIdentity)
                    .join(
                        MedicationIdentityIngredient,
                        MedicationIdentityIngredient.ingredient_identity_id
                        == MedicationIdentity.id,
                    )
                    .where(MedicationIdentityIngredient.identity_id == identity.id)
                ).all()
            ingredient_ids = set()
            for ingredient in ingredient_rows:
                if ingredient.term_type != "IN":
                    continue
                ingredient_identity_by_id[ingredient.id] = ingredient
                ingredient_ids.add(ingredient.id)
            if not ingredient_ids:
                unresolved.append(identifier)
            ingredients_by_requested_id[str(index)] = ingredient_ids

        duplicated = _duplicate_ingredient_identifiers(
            ingredients_by_requested_id,
            ingredient_identity_by_id,
        )
        if unresolved:
            return DrugInteractionLookupResponse(
                requested_rxnorm_ids=rxnorm_ids,
                unresolved_rxnorm_ids=list(dict.fromkeys(unresolved)),
                status="unresolved",
                interaction_provider_available=False,
                duplicate_ingredient_ids=duplicated,
                message=(
                    "One or more normalized identities are unknown or lack a "
                    "verified ingredient mapping. No interaction conclusion is "
                    "available for this request."
                ),
            )

        ingredient_identifiers = {
            ingredient.provider_identifier
            for ingredient in ingredient_identity_by_id.values()
        }
        provider_result = await self._interaction_provider.lookup_interactions(
            db,
            ingredient_identifiers,
        )
        if provider_result.status == "unavailable":
            return DrugInteractionLookupResponse(
                requested_rxnorm_ids=rxnorm_ids,
                status="unavailable",
                interaction_provider_available=False,
                duplicate_ingredient_ids=duplicated,
                provider_error_code=provider_result.error_code,
                message=_NO_PROVIDER_MESSAGE,
            )

        matches = [
            _interaction_reference(db, record) for record in provider_result.records
        ]
        if matches:
            status = "records_found"
            message = (
                "Provider-sourced interaction records were returned. This is not "
                "a complete safety assessment or a medication-change recommendation."
            )
        else:
            status = "no_verified_record"
            message = (
                "No record was returned by the enabled dataset. Dataset coverage "
                "may be incomplete; absence of a record is not evidence of safety."
            )
        return DrugInteractionLookupResponse(
            requested_rxnorm_ids=rxnorm_ids,
            status=status,
            interaction_provider_available=True,
            duplicate_ingredient_ids=duplicated,
            matches=matches,
            message=message,
        )


def _provider_status_response(status) -> DrugProviderStatus:
    return DrugProviderStatus(
        provider_key=status.metadata.provider_key,
        provider_name=status.metadata.provider_name,
        dataset_name=status.metadata.dataset_name,
        role=status.metadata.role,
        jurisdiction=status.metadata.jurisdiction,
        coverage_description=status.metadata.coverage_description,
        access_url=status.metadata.access_url,
        documentation_url=status.metadata.documentation_url,
        license_url=status.metadata.license_url,
        license_summary=status.metadata.license_summary,
        structured_interactions=status.metadata.structured_interactions,
        status=status.status,
        dataset_version=status.dataset_version,
        error_code=status.error_code,
    )


def _duplicate_ingredient_identifiers(
    ingredients_by_requested_id: dict[str, set[int]],
    ingredient_identity_by_id: dict[int, MedicationIdentity],
) -> list[str]:
    ingredient_sources: dict[int, set[str]] = {}
    for requested_id, ingredient_ids in ingredients_by_requested_id.items():
        for ingredient_id in ingredient_ids:
            ingredient_sources.setdefault(ingredient_id, set()).add(requested_id)
    duplicates = [
        ingredient_identity_by_id[ingredient_id].provider_identifier
        for ingredient_id, source_ids in ingredient_sources.items()
        if len(source_ids) > 1 and ingredient_id in ingredient_identity_by_id
    ]
    return sorted(set(duplicates))


def _interaction_reference(
    db: Session,
    record,
) -> DrugInteractionReference:
    ingredient_a = db.get(MedicationIdentity, record.ingredient_a_id)
    ingredient_b = db.get(MedicationIdentity, record.ingredient_b_id)
    if ingredient_a is None or ingredient_b is None:
        raise RuntimeError(
            "Stored interaction data has an invalid ingredient reference"
        )
    if (
        ingredient_a.provider_key != "rxnorm"
        or ingredient_b.provider_key != "rxnorm"
        or ingredient_a.term_type != "IN"
        or ingredient_b.term_type != "IN"
    ):
        raise RuntimeError(
            "Stored interaction data does not reference RxNorm ingredients"
        )
    return DrugInteractionReference(
        provider_key=record.provider_key,
        dataset_version=record.dataset_version,
        provider_record_id=record.provider_record_id,
        ingredient_a=IdentityIngredientReference(
            provider_identifier=ingredient_a.provider_identifier,
            canonical_name=ingredient_a.canonical_name,
            term_type=ingredient_a.term_type,
        ),
        ingredient_b=IdentityIngredientReference(
            provider_identifier=ingredient_b.provider_identifier,
            canonical_name=ingredient_b.canonical_name,
            term_type=ingredient_b.term_type,
        ),
        severity=record.severity,
        description=record.description,
        source_reference_url=record.source_reference_url,
        source_locator=record.source_locator,
    )
