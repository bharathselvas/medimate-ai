import asyncio
from datetime import datetime, timezone

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.dependencies import (
    get_drug_safety_service,
    get_medication_identity_service,
)
from app.database.base import Base
from app.database.session import create_database_engine
from app.models import (
    DrugDataProvider,
    DrugInteractionRecord,
    Medication,
    MedicationIdentity,
    MedicationIdentityIngredient,
)
from app.schemas.drug_safety import (
    DrugInteractionLookupResponse,
    DrugProviderStatus,
    DrugSafetyProviderStatusResponse,
)
from app.services.drug_data_providers import (
    IdentityLookupResult,
    IngredientIdentity,
    NormalizedIdentity,
    PersistedInteractionProvider,
    ProviderMetadata,
    ProviderStatus,
    ProviderUnavailableError,
    RxNormProvider,
)
from app.services.drug_safety import DrugSafetyService
from app.services.medication_identity import MedicationIdentityService

_RXNORM_SOURCE = "https://rxnav.nlm.nih.gov/REST/rxcui/"


def _rxnorm_identity_provider_metadata() -> ProviderMetadata:
    return RxNormProvider().metadata


class FakeIdentityProvider:
    metadata = _rxnorm_identity_provider_metadata()

    def __init__(self, result: IdentityLookupResult):
        self.result = result

    async def get_status(self):
        return ProviderStatus(
            metadata=self.metadata,
            status="available",
            dataset_version="2026-12-07",
        )

    async def lookup_medication(self, **kwargs):
        return self.result


def _combined_identity() -> NormalizedIdentity:
    return NormalizedIdentity(
        provider_identifier="900001",
        canonical_name="ingredient one 325 MG / ingredient two 97.5 MG Oral Tablet [ComboBrand]",
        term_type="SBD",
        brand_name="ComboBrand",
        generic_name="ingredient one, ingredient two",
        strength="325mg / 97.5mg",
        dosage_form="Oral Tablet",
        route="oral",
        source_url=f"{_RXNORM_SOURCE}900001/properties.json",
        provider_version="2026-12-07",
        ingredients=(
            IngredientIdentity("900101", "ingredient one"),
            IngredientIdentity("900102", "ingredient two"),
        ),
    )


def _identity_result() -> IdentityLookupResult:
    identity = _combined_identity()
    return IdentityLookupResult(
        status="resolved",
        identity=identity,
        candidates=(identity,),
        provider_version=identity.provider_version,
    )


def _init_db(tmp_path):
    engine = create_database_engine(f"sqlite:///{tmp_path / 'safety.db'}")
    Base.metadata.create_all(engine)
    with Session(engine) as db:
        db.add(
            DrugDataProvider(
                provider_key="rxnorm",
                dataset_name="RxNorm",
                provider_name="NLM RxNorm API",
                jurisdiction="United States",
                coverage_description="Terminology-only test fixture.",
                access_url="https://rxnav.nlm.nih.gov/RxNormAPIs.html",
                license_url="https://lhncbc.nlm.nih.gov/RxNav/TermsofService.html",
                license_summary="Test fixture metadata.",
                structured_interactions=False,
                enabled=False,
                availability_status="unknown",
            )
        )
        db.commit()
    return engine


def test_rxnorm_resolves_unique_product_and_preserves_multiple_ingredients(
    monkeypatch,
):
    provider = RxNormProvider()
    candidate_name = (
        "ingredient one 325 MG / ingredient two 97.5 MG Oral Tablet [ComboBrand]"
    )

    async def get_json(path, params=None):
        if path == "drugs.json":
            return {
                "drugGroup": {
                    "conceptGroup": [
                        {
                            "tty": "SBD",
                            "conceptProperties": [
                                {
                                    "rxcui": "900001",
                                    "name": candidate_name,
                                    "synonym": "ComboBrand 325 MG / 97.5 MG Oral Tablet",
                                    "tty": "SBD",
                                    "suppress": "N",
                                }
                            ],
                        }
                    ]
                }
            }
        if path == "version.json":
            return {"version": "2026-12-07"}
        term_type = params["tty"]
        related = {
            "IN": [
                {"rxcui": "900101", "name": "ingredient one"},
                {"rxcui": "900102", "name": "ingredient two"},
            ],
            "DF": [{"rxcui": "500", "name": "Oral Tablet"}],
            "BN": [{"rxcui": "501", "name": "ComboBrand"}],
        }[term_type]
        return {"relatedGroup": {"conceptGroup": [{"conceptProperties": related}]}}

    monkeypatch.setattr(provider, "_get_json", get_json)
    result = asyncio.run(
        provider.lookup_medication(
            name="ComboBrand",
            strength="325 mg / 97.5 mg",
            dosage_form="tablet",
            route="oral",
        )
    )

    assert result.status == "resolved"
    assert result.identity is not None
    assert result.identity.provider_identifier == "900001"
    assert [item.provider_identifier for item in result.identity.ingredients] == [
        "900101",
        "900102",
    ]
    assert result.identity.brand_name == "ComboBrand"
    assert result.identity.dosage_form == "Oral Tablet"
    assert result.identity.route == "oral"

    partial_name = asyncio.run(provider.lookup_medication(name="ingredient one"))
    assert partial_name.status == "ambiguous"
    assert partial_name.identity is None


def test_bare_brand_name_remains_ambiguous():
    provider = RxNormProvider()

    async def get_json(path, params=None):
        return {
            "drugGroup": {
                "conceptGroup": [
                    {
                        "tty": "SBD",
                        "conceptProperties": [
                            {
                                "rxcui": "101",
                                "name": "ingredient 200 MG Oral Tablet [BrandX]",
                                "synonym": "BrandX 200 MG Oral Tablet",
                                "tty": "SBD",
                                "suppress": "N",
                            },
                            {
                                "rxcui": "102",
                                "name": "ingredient 400 MG Oral Tablet [BrandX]",
                                "synonym": "BrandX 400 MG Oral Tablet",
                                "tty": "SBD",
                                "suppress": "N",
                            },
                        ],
                    }
                ]
            }
        }

    provider._get_json = get_json
    result = asyncio.run(provider.lookup_medication(name="BrandX"))

    assert result.status == "ambiguous"
    assert result.identity is None
    assert {item.provider_identifier for item in result.candidates} == {"101", "102"}


def test_unknown_identity_and_provider_outage_are_not_resolved(monkeypatch):
    provider = RxNormProvider()

    async def empty_result(path, params=None):
        return {"drugGroup": {"name": None}}

    monkeypatch.setattr(provider, "_get_json", empty_result)
    unresolved = asyncio.run(provider.lookup_medication(name="NotARealMedication"))
    assert unresolved.status == "unresolved"
    assert unresolved.reason_code == "no_rxnorm_match"

    async def provider_error(path, params=None):
        raise ProviderUnavailableError

    monkeypatch.setattr(provider, "_get_json", provider_error)
    unavailable = asyncio.run(provider.lookup_medication(name="BrandX"))
    assert unavailable.status == "unavailable"
    assert unavailable.reason_code == "terminology_provider_unavailable"


def test_medication_resolution_persists_identity_and_keeps_original_name(tmp_path):
    engine = _init_db(tmp_path)
    try:
        with Session(engine) as db:
            medication = Medication(
                medicine_name="ComboBrand",
                strength="325 mg / 97.5 mg",
                route="oral",
                instructions="",
            )
            db.add(medication)
            db.commit()
            medication_id = medication.id

            service = MedicationIdentityService(
                FakeIdentityProvider(_identity_result())
            )
            result = asyncio.run(service.resolve_medication_record(db, medication_id))
            assert result.status == "resolved"
            assert result.original_medicine_name == "ComboBrand"
            assert result.identity.provider_identifier == "900001"
            assert len(result.identity.ingredients) == 2
            assert db.get(Medication, medication_id).medicine_name == "ComboBrand"

            saved = service.get_saved_resolution(db, medication_id)
            assert saved.status == "resolved"
            assert saved.identity.provider_identifier == "900001"
            assert len(saved.identity.ingredients) == 2
            assert len(db.scalars(select(MedicationIdentity)).all()) == 3
            assert len(db.scalars(select(MedicationIdentityIngredient)).all()) == 2
    finally:
        engine.dispose()


def test_unknown_normalized_ids_report_unresolved_not_no_interaction(tmp_path):
    engine = _init_db(tmp_path)
    try:
        service = DrugSafetyService(
            FakeIdentityProvider(_identity_result()),
            PersistedInteractionProvider(),
        )
        with Session(engine) as db:
            result = asyncio.run(service.lookup_interactions(db, ["700001", "700002"]))
        assert result.status == "unresolved"
        assert result.unresolved_rxnorm_ids == ["700001", "700002"]
        assert result.matches == []
        assert not result.coverage_complete
    finally:
        engine.dispose()


def test_missing_interaction_provider_is_explicit_and_duplicate_ingredients_surface(
    tmp_path,
):
    engine = _init_db(tmp_path)
    try:
        with Session(engine) as db:
            shared = MedicationIdentity(
                provider_key="rxnorm",
                provider_identifier="900101",
                canonical_name="ingredient one",
                term_type="IN",
                source_url=f"{_RXNORM_SOURCE}900101/properties.json",
            )
            first = MedicationIdentity(
                provider_key="rxnorm",
                provider_identifier="900201",
                canonical_name="ingredient one 10 MG Oral Tablet [Brand A]",
                term_type="SBD",
                source_url=f"{_RXNORM_SOURCE}900201/properties.json",
            )
            second = MedicationIdentity(
                provider_key="rxnorm",
                provider_identifier="900202",
                canonical_name="ingredient one 20 MG Oral Tablet [Brand B]",
                term_type="SBD",
                source_url=f"{_RXNORM_SOURCE}900202/properties.json",
            )
            db.add_all([shared, first, second])
            db.flush()
            db.add_all(
                [
                    MedicationIdentityIngredient(
                        identity_id=first.id,
                        ingredient_identity_id=shared.id,
                    ),
                    MedicationIdentityIngredient(
                        identity_id=second.id,
                        ingredient_identity_id=shared.id,
                    ),
                ]
            )
            db.commit()
            service = DrugSafetyService(
                FakeIdentityProvider(_identity_result()),
                PersistedInteractionProvider(),
            )
            result = asyncio.run(service.lookup_interactions(db, ["900201", "900202"]))
            repeated = asyncio.run(
                service.lookup_interactions(db, ["900201", "900201"])
            )

        assert result.status == "unavailable"
        assert not result.interaction_provider_available
        assert result.duplicate_ingredient_ids == ["900101"]
        assert "not evidence" in result.message
        assert result.matches == []
        assert repeated.duplicate_ingredient_ids == ["900101"]
    finally:
        engine.dispose()


def test_provider_sourced_interaction_provenance_is_returned_verbatim(tmp_path):
    engine = _init_db(tmp_path)
    try:
        with Session(engine) as db:
            ingredient_a = MedicationIdentity(
                provider_key="rxnorm",
                provider_identifier="910101",
                canonical_name="test ingredient A",
                term_type="IN",
                source_url=f"{_RXNORM_SOURCE}910101/properties.json",
            )
            ingredient_b = MedicationIdentity(
                provider_key="rxnorm",
                provider_identifier="910102",
                canonical_name="test ingredient B",
                term_type="IN",
                source_url=f"{_RXNORM_SOURCE}910102/properties.json",
            )
            product_a = MedicationIdentity(
                provider_key="rxnorm",
                provider_identifier="910201",
                canonical_name="test ingredient A 10 MG Tablet",
                term_type="SCD",
                source_url=f"{_RXNORM_SOURCE}910201/properties.json",
            )
            product_b = MedicationIdentity(
                provider_key="rxnorm",
                provider_identifier="910202",
                canonical_name="test ingredient B 10 MG Tablet",
                term_type="SCD",
                source_url=f"{_RXNORM_SOURCE}910202/properties.json",
            )
            provider = DrugDataProvider(
                provider_key="synthetic_fixture_provider",
                dataset_name="Synthetic test fixture",
                provider_name="Synthetic test provider",
                jurisdiction="Test-only",
                coverage_description="Synthetic records used only by automated tests.",
                access_url="https://example.invalid/test-api",
                license_url="https://example.invalid/test-terms",
                license_summary="Synthetic fixture; not a production source.",
                structured_interactions=True,
                enabled=True,
                dataset_version="fixture-v1",
                availability_status="available",
                checked_at=datetime.now(timezone.utc),
            )
            db.add_all(
                [
                    ingredient_a,
                    ingredient_b,
                    product_a,
                    product_b,
                    provider,
                ]
            )
            db.flush()
            db.add_all(
                [
                    MedicationIdentityIngredient(
                        identity_id=product_a.id,
                        ingredient_identity_id=ingredient_a.id,
                    ),
                    MedicationIdentityIngredient(
                        identity_id=product_b.id,
                        ingredient_identity_id=ingredient_b.id,
                    ),
                ]
            )
            db.add(
                DrugInteractionRecord(
                    provider_key=provider.provider_key,
                    dataset_version="fixture-v1",
                    provider_record_id="fixture-record-1",
                    ingredient_a_id=ingredient_a.id,
                    ingredient_b_id=ingredient_b.id,
                    severity="fixture severity",
                    description="Fixture description; not medical data.",
                    source_reference_url="https://example.invalid/fixture-record",
                    source_locator="fixture-only",
                )
            )
            db.commit()
            service = DrugSafetyService(
                FakeIdentityProvider(_identity_result()),
                PersistedInteractionProvider(),
            )
            result = asyncio.run(service.lookup_interactions(db, ["910201", "910202"]))

        assert result.status == "records_found"
        assert result.coverage_complete is False
        assert result.matches[0].provider_record_id == "fixture-record-1"
        assert result.matches[0].severity == "fixture severity"
        assert result.matches[0].description == "Fixture description; not medical data."
        assert (
            result.matches[0].source_reference_url
            == "https://example.invalid/fixture-record"
        )
    finally:
        engine.dispose()


def test_provider_status_reports_missing_and_unavailable_datasets(tmp_path):
    engine = _init_db(tmp_path)
    try:
        service = DrugSafetyService(
            FakeIdentityProvider(_identity_result()),
            PersistedInteractionProvider(),
        )
        with Session(engine) as db:
            no_provider = asyncio.run(service.provider_status(db))
            assert not no_provider.interaction_checking_enabled
            assert no_provider.providers[-1].error_code == (
                "no_interaction_provider_configured"
            )
            db.add(
                DrugDataProvider(
                    provider_key="offline_fixture",
                    dataset_name="Offline test fixture",
                    provider_name="Offline test provider",
                    jurisdiction="Test-only",
                    coverage_description="Only an outage test fixture.",
                    access_url="https://example.invalid/test",
                    license_url="https://example.invalid/terms",
                    license_summary="Test fixture only.",
                    structured_interactions=True,
                    enabled=True,
                    dataset_version="offline-v1",
                    availability_status="unavailable",
                    safe_error_code="provider_unavailable",
                )
            )
            db.commit()
            outage = asyncio.run(service.provider_status(db))
            assert not outage.interaction_checking_enabled
            assert outage.providers[-1].error_code == "provider_unavailable"
    finally:
        engine.dispose()


def test_safety_api_routes_are_additive_and_return_safe_results(api_context):
    from app.schemas.drug_safety import (
        MedicationIdentityLookupResponse,
    )

    client, _ = api_context

    class FakeIdentityService:
        async def lookup(self, **kwargs):
            return MedicationIdentityLookupResponse(
                original_medicine_name=kwargs["name"],
                status="ambiguous",
                reason_code="identity_requires_more_specific_product_details",
                message="More details are required.",
            )

    class FakeSafetyService:
        async def provider_status(self, db):
            return DrugSafetyProviderStatusResponse(
                providers=[
                    DrugProviderStatus(
                        provider_key="rxnorm",
                        provider_name="NLM RxNorm API",
                        dataset_name="RxNorm",
                        role="terminology",
                        jurisdiction="United States",
                        coverage_description="Terminology only.",
                        access_url="https://rxnav.nlm.nih.gov/RxNormAPIs.html",
                        documentation_url="https://rxnav.nlm.nih.gov/RxNormAPIs.html",
                        license_url="https://lhncbc.nlm.nih.gov/RxNav/TermsofService.html",
                        license_summary="NLM API terms apply.",
                        structured_interactions=False,
                        status="available",
                    )
                ],
                interaction_checking_enabled=False,
                interaction_status="unavailable",
            )

        async def lookup_interactions(self, db, ids):
            return DrugInteractionLookupResponse(
                requested_rxnorm_ids=ids,
                status="unavailable",
                interaction_provider_available=False,
                message="No verified dataset is configured.",
            )

    client.app.dependency_overrides[get_medication_identity_service] = (
        lambda: FakeIdentityService()
    )
    client.app.dependency_overrides[get_drug_safety_service] = (
        lambda: FakeSafetyService()
    )
    lookup = client.get(
        "/api/v1/safety/identities/lookup",
        params={"name": "BrandX"},
    )
    assert lookup.status_code == 200
    assert lookup.json()["status"] == "ambiguous"

    status = client.get("/api/v1/safety/providers")
    assert status.status_code == 200
    assert status.json()["interaction_checking_enabled"] is False

    interactions = client.get(
        "/api/v1/safety/interactions",
        params=[("rxnorm_id", "900001"), ("rxnorm_id", "900002")],
    )
    assert interactions.status_code == 200
    assert interactions.json()["status"] == "unavailable"
    assert interactions.json()["coverage_complete"] is False

    invalid_id = client.get(
        "/api/v1/safety/interactions",
        params=[("rxnorm_id", "900001"), ("rxnorm_id", "abc")],
    )
    assert invalid_id.status_code == 422
