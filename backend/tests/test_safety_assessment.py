import asyncio
from datetime import datetime, timezone

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.dependencies import get_safety_assessment_service
from app.database.base import Base
from app.database.session import create_database_engine
from app.models import (
    Allergy,
    DrugDataProvider,
    Medication,
    MedicationIdentity,
    MedicationIdentityIngredient,
    MedicationIdentityResolution,
)
from app.schemas.drug_safety import (
    MedicationSafetyAssessmentResponse,
)
from app.services.drug_data_providers import (
    IngredientLookupResult,
    NormalizedIdentity,
    PersistedInteractionProvider,
    ProviderStatus,
    RxNormProvider,
)
from app.services.drug_safety import DrugSafetyService
from app.services.safety_assessment import MedicationSafetyAssessmentService


_RXNORM_API = "https://rxnav.nlm.nih.gov/REST"


class FakeIdentityProvider:
    metadata = RxNormProvider().metadata

    def __init__(self, allergy_results=None):
        self.allergy_results = allergy_results or {}

    async def get_status(self):
        return ProviderStatus(
            metadata=self.metadata,
            status="available",
            dataset_version="test-version",
        )

    async def lookup_ingredient(self, *, name):
        return self.allergy_results.get(
            name.casefold(),
            IngredientLookupResult(
                status="unresolved",
                reason_code="no_exact_rxnorm_ingredient",
            ),
        )


def _database(tmp_path):
    engine = create_database_engine(f"sqlite:///{tmp_path / 'assessment.db'}")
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


def _ingredient(db, identifier, name):
    row = db.scalar(
        select(MedicationIdentity).where(
            MedicationIdentity.provider_key == "rxnorm",
            MedicationIdentity.provider_identifier == identifier,
        )
    )
    if row is not None:
        return row
    row = MedicationIdentity(
        provider_key="rxnorm",
        provider_identifier=identifier,
        canonical_name=name,
        term_type="IN",
        source_url=f"{_RXNORM_API}/rxcui/{identifier}/properties.json",
        provider_version="test-version",
    )
    db.add(row)
    db.flush()
    return row


def _medication(
    db,
    name,
    strength,
    ingredients=(),
    status="active",
    resolved=True,
):
    medication = Medication(
        medicine_name=name,
        strength=strength,
        dosage_unit="tablet",
        frequency="once daily",
        instructions="",
        status=status,
    )
    db.add(medication)
    db.flush()
    if status != "active" or not resolved:
        return medication

    identity = MedicationIdentity(
        provider_key="rxnorm",
        provider_identifier=f"9{medication.id:05}",
        canonical_name=f"{name} {strength or ''}".strip(),
        term_type="SBD",
        strength=strength,
        source_url=(f"{_RXNORM_API}/rxcui/9{medication.id:05}/properties.json"),
        provider_version="test-version",
    )
    db.add(identity)
    db.flush()
    for ingredient_id, ingredient_name in ingredients:
        ingredient = _ingredient(db, ingredient_id, ingredient_name)
        db.add(
            MedicationIdentityIngredient(
                identity_id=identity.id,
                ingredient_identity_id=ingredient.id,
            )
        )
    db.add(
        MedicationIdentityResolution(
            medication_id=medication.id,
            identity_id=identity.id,
            provider_key="rxnorm",
            status="resolved",
            original_medicine_name=name,
            candidate_identities=[],
            provider_version="test-version",
            resolved_at=datetime.now(timezone.utc),
        )
    )
    return medication


def _provider_identity(identifier, name):
    return NormalizedIdentity(
        provider_identifier=identifier,
        canonical_name=name,
        term_type="IN",
        brand_name=None,
        generic_name=None,
        strength=None,
        dosage_form=None,
        route=None,
        source_url=f"{_RXNORM_API}/rxcui/{identifier}/properties.json",
        provider_version="test-version",
        ingredients=(),
    )


def _service(identity_provider=None):
    provider = identity_provider or FakeIdentityProvider()
    return MedicationSafetyAssessmentService(
        provider,
        DrugSafetyService(provider, PersistedInteractionProvider()),
    )


def test_duplicate_ingredients_include_combination_products_and_strengths(tmp_path):
    engine = _database(tmp_path)
    try:
        with Session(engine) as db:
            _medication(db, "Brand A", "10 mg", [("101", "ingredient one")])
            _medication(db, "Brand B", "20 mg", [("101", "ingredient one")])
            _medication(
                db,
                "Combination C",
                "5 mg / 10 mg",
                [("101", "ingredient one"), ("102", "ingredient two")],
            )
            db.commit()
            result = asyncio.run(_service().assess(db))

        assert result.active_medication_count == 3
        assert len(result.duplicate_ingredient_findings) == 1
        finding = result.duplicate_ingredient_findings[0]
        assert finding.ingredient.provider_identifier == "101"
        assert [item.medicine_name for item in finding.medications] == [
            "Brand A",
            "Brand B",
            "Combination C",
        ]
        assert "strength differences do not establish" in finding.message
        assert result.interaction_status == "unavailable"
        assert result.interaction_findings is None
        assert result.assessment_status == "partially_completed"
    finally:
        engine.dispose()


def test_unresolved_same_brand_is_not_guessed_and_inactive_meds_are_excluded(
    tmp_path,
):
    engine = _database(tmp_path)
    try:
        with Session(engine) as db:
            _medication(db, "Brand X", "10 mg", resolved=False)
            _medication(db, "Brand X", "20 mg", resolved=False)
            _medication(db, "Paused", "10 mg", status="paused")
            _medication(db, "Stopped", "10 mg", status="discontinued")
            db.commit()
            result = asyncio.run(_service().assess(db))

        assert result.active_medication_count == 2
        assert result.duplicate_ingredient_findings == []
        assert len(result.unresolved_medication_identities) == 2
        assert all(
            item.status == "not_attempted"
            for item in result.unresolved_medication_identities
        )
        assert result.assessment_status == "partially_completed"
    finally:
        engine.dispose()


def test_changed_strength_invalidates_saved_identity_for_assessment(tmp_path):
    engine = _database(tmp_path)
    try:
        with Session(engine) as db:
            medication = _medication(
                db, "Medicine", "10 mg", [("101", "ingredient one")]
            )
            db.commit()
            medication.strength = "20 mg"
            db.commit()

            result = asyncio.run(_service().assess(db))

        assert result.unresolved_medication_identities[0].reason_code == (
            "identity_strength_does_not_match_current_record"
        )
        assert result.duplicate_ingredient_findings == []
        assert result.interaction_status == "unresolved"
    finally:
        engine.dispose()


def test_rxnorm_allergy_lookup_requires_an_exact_ingredient_concept(monkeypatch):
    provider = RxNormProvider()

    async def get_json(path, params=None):
        if path == "version.json":
            return {"version": "test-version"}
        return {
            "drugGroup": {
                "conceptGroup": [
                    {
                        "tty": "IN",
                        "conceptProperties": [
                            {
                                "rxcui": "101",
                                "name": "Ingredient One",
                                "tty": "IN",
                                "suppress": "N",
                            }
                        ],
                    },
                    {
                        "tty": "SBD",
                        "conceptProperties": [
                            {
                                "rxcui": "201",
                                "name": "ingredient one 10 MG Oral Tablet [Brand]",
                                "tty": "SBD",
                                "suppress": "N",
                            }
                        ],
                    },
                ]
            }
        }

    monkeypatch.setattr(provider, "_get_json", get_json)
    exact = asyncio.run(provider.lookup_ingredient(name=" ingredient one "))
    partial = asyncio.run(provider.lookup_ingredient(name="ingredient"))

    assert exact.status == "resolved"
    assert exact.identity is not None
    assert exact.identity.provider_identifier == "101"
    assert partial.status == "unresolved"
    assert partial.reason_code == "no_exact_rxnorm_ingredient"


def test_exact_allergy_ingredient_match_and_unresolved_allergy_mapping(tmp_path):
    engine = _database(tmp_path)
    try:
        identity_provider = FakeIdentityProvider(
            {
                "ingredient one": IngredientLookupResult(
                    status="resolved",
                    identity=_provider_identity("101", "ingredient one"),
                )
            }
        )
        with Session(engine) as db:
            medication = _medication(
                db,
                "Combination medicine",
                "5 mg / 10 mg",
                [("101", "ingredient one"), ("102", "ingredient two")],
            )
            db.add_all(
                [
                    Allergy(name="Ingredient One", reaction="rash"),
                    Allergy(name="unrecognized allergen"),
                ]
            )
            db.commit()
            result = asyncio.run(_service(identity_provider).assess(db))

        assert len(result.allergy_conflict_findings) == 1
        conflict = result.allergy_conflict_findings[0]
        assert conflict.original_description == "Ingredient One"
        assert conflict.medication.medication_id == medication.id
        assert conflict.ingredient.provider_identifier == "101"
        assert conflict.ingredient.source_url.endswith("/rxcui/101/properties.json")
        assert len(result.unresolved_allergy_mappings) == 1
        assert result.unresolved_allergy_mappings[0].original_description == (
            "unrecognized allergen"
        )
        assert result.assessment_status == "partially_completed"
    finally:
        engine.dispose()


def test_unavailable_terminology_and_interaction_provider_are_explicit(tmp_path):
    engine = _database(tmp_path)

    class OfflineIdentityProvider(FakeIdentityProvider):
        async def lookup_ingredient(self, *, name):
            return IngredientLookupResult(
                status="unavailable",
                reason_code="terminology_provider_unavailable",
            )

    try:
        with Session(engine) as db:
            _medication(db, "Medicine", "10 mg", [("101", "ingredient one")])
            db.add(Allergy(name="ingredient one"))
            db.commit()
            result = asyncio.run(_service(OfflineIdentityProvider()).assess(db))

        assert result.interaction_status == "unavailable"
        assert result.interaction_findings is None
        assert result.unresolved_allergy_mappings[0].status == "unavailable"
        assert result.interaction_provider_status[0].status == "unavailable"
        unavailable = {item.check: item for item in result.checks_unavailable}
        assert "drug_drug_interaction_check" in unavailable
        assert unavailable["drug_drug_interaction_check"].error_code == (
            "no_interaction_provider_configured"
        )
    finally:
        engine.dispose()


def test_configured_but_unavailable_interaction_provider_reports_outage(tmp_path):
    engine = _database(tmp_path)
    try:
        with Session(engine) as db:
            db.add(
                DrugDataProvider(
                    provider_key="offline_fixture",
                    dataset_name="Offline test fixture",
                    provider_name="Offline test provider",
                    jurisdiction="Test-only",
                    coverage_description="Synthetic outage fixture.",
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

            result = asyncio.run(_service().assess(db))

        assert result.interaction_status == "unavailable"
        assert result.interaction_provider_status[0].error_code == (
            "provider_unavailable"
        )
        interaction_check = next(
            check
            for check in result.checks_unavailable
            if check.check == "drug_drug_interaction_check"
        )
        assert interaction_check.error_code == "provider_unavailable"
    finally:
        engine.dispose()


def test_empty_list_reports_unavailable_ddi_without_claiming_clearance(tmp_path):
    engine = _database(tmp_path)
    try:
        with Session(engine) as db:
            result = asyncio.run(_service().assess(db))

        assert result.active_medication_count == 0
        assert result.duplicate_ingredient_findings == []
        assert result.allergy_conflict_findings == []
        assert result.interaction_status == "unavailable"
        assert result.assessment_status == "partially_completed"
        assert "not a safety clearance" in result.assessment_message
    finally:
        engine.dispose()


def test_assessment_does_not_modify_medication_or_allergy_records(tmp_path):
    engine = _database(tmp_path)
    try:
        with Session(engine) as db:
            medication = _medication(
                db, "Medicine", "10 mg", [("101", "ingredient one")]
            )
            allergy = Allergy(name="unmapped allergy")
            db.add(allergy)
            db.commit()
            before = (
                medication.medicine_name,
                medication.status,
                medication.updated_at,
                allergy.name,
                allergy.updated_at,
            )

            asyncio.run(_service().assess(db))

            after = (
                medication.medicine_name,
                medication.status,
                medication.updated_at,
                allergy.name,
                allergy.updated_at,
            )
            assert before == after
            assert not db.new
            assert not db.dirty
            assert not db.deleted
    finally:
        engine.dispose()


def test_assessment_endpoint_is_additive_and_uses_response_schema(api_context):
    client, _ = api_context

    class FakeAssessmentService:
        async def assess(self, db):
            return MedicationSafetyAssessmentResponse(
                assessment_timestamp=datetime.now(timezone.utc),
                assessment_status="partially_completed",
                assessment_message="This is not a safety clearance.",
                active_medication_count=0,
                duplicate_ingredient_findings=[],
                allergy_conflict_findings=[],
                unresolved_medication_identities=[],
                unresolved_allergy_mappings=[],
                interaction_status="unavailable",
                interaction_provider_status=[],
                interaction_findings=None,
                checks_performed=[
                    "duplicate_ingredient_detection",
                    "allergy_conflict_detection",
                ],
                checks_unavailable=[
                    {
                        "check": "drug_drug_interaction_check",
                        "reason": "No verified provider is configured.",
                        "error_code": "no_interaction_provider_configured",
                    }
                ],
                check_results=[
                    {
                        "check": "duplicate_ingredient_detection",
                        "status": "performed",
                        "message": "No active medications were present.",
                    },
                    {
                        "check": "allergy_conflict_detection",
                        "status": "performed",
                        "message": "No allergies were present.",
                    },
                    {
                        "check": "drug_drug_interaction_check",
                        "status": "unavailable",
                        "message": "No verified dataset is available.",
                    },
                ],
            )

    client.app.dependency_overrides[get_safety_assessment_service] = (
        lambda: FakeAssessmentService()
    )
    response = client.get("/api/v1/safety/assessment")
    assert response.status_code == 200
    assert response.json()["assessment_status"] == "partially_completed"
    assert response.json()["interaction_findings"] is None
