from __future__ import annotations

import asyncio
from dataclasses import dataclass
import re
import time
from typing import Any, Literal, Protocol

import httpx
from sqlalchemy import or_, select
from sqlalchemy.orm import Session

from app.models import DrugDataProvider, DrugInteractionRecord, MedicationIdentity


_RXNORM_API_DOCUMENTATION_URL = "https://lhncbc.nlm.nih.gov/RxNav/APIs/RxNormAPIs.html"
_RXNORM_API_TERMS_URL = "https://lhncbc.nlm.nih.gov/RxNav/TermsofService.html"
_RXNORM_API_BASE_URL = "https://rxnav.nlm.nih.gov/REST"
_RXNORM_CACHE_SECONDS = 12 * 60 * 60
_RXNORM_SUPPORTED_TERMS = {"SBD", "SCD", "IN"}
_STRENGTH_PATTERN = re.compile(
    r"\d+(?:\.\d+)?\s*(?:MCG|UG|MG|G|KG|ML|L|MEQ|MMOL|UNITS?|%)",
    re.IGNORECASE,
)


class ProviderUnavailableError(Exception):
    pass


@dataclass(frozen=True)
class ProviderMetadata:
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


@dataclass(frozen=True)
class ProviderStatus:
    metadata: ProviderMetadata
    status: Literal["available", "unavailable"]
    dataset_version: str | None = None
    error_code: str | None = None


@dataclass(frozen=True)
class IngredientIdentity:
    provider_identifier: str
    canonical_name: str
    term_type: str = "IN"


@dataclass(frozen=True)
class NormalizedIdentity:
    provider_identifier: str
    canonical_name: str
    term_type: str
    brand_name: str | None
    generic_name: str | None
    strength: str | None
    dosage_form: str | None
    route: str | None
    source_url: str
    provider_version: str | None
    ingredients: tuple[IngredientIdentity, ...]


@dataclass(frozen=True)
class IdentityLookupResult:
    status: Literal["resolved", "ambiguous", "unresolved", "unavailable"]
    identity: NormalizedIdentity | None = None
    candidates: tuple[NormalizedIdentity, ...] = ()
    provider_version: str | None = None
    reason_code: str | None = None


@dataclass(frozen=True)
class IngredientLookupResult:
    status: Literal["resolved", "ambiguous", "unresolved", "unavailable"]
    identity: NormalizedIdentity | None = None
    provider_version: str | None = None
    reason_code: str | None = None


@dataclass(frozen=True)
class InteractionProviderResult:
    status: Literal["available", "unavailable"]
    records: tuple[Any, ...] = ()
    provider_keys: tuple[str, ...] = ()
    dataset_versions: tuple[str, ...] = ()
    error_code: str | None = None


class MedicationIdentityProvider(Protocol):
    @property
    def metadata(self) -> ProviderMetadata:
        ...

    async def get_status(self) -> ProviderStatus:
        ...

    async def lookup_medication(
        self,
        *,
        name: str,
        strength: str | None = None,
        dosage_form: str | None = None,
        route: str | None = None,
    ) -> IdentityLookupResult:
        ...

    async def lookup_ingredient(self, *, name: str) -> IngredientLookupResult:
        ...

    async def normalize_ingredients(
        self,
        provider_identifier: str,
    ) -> tuple[IngredientIdentity, ...]:
        ...


class InteractionDataProvider(Protocol):
    @property
    def metadata(self) -> ProviderMetadata:
        ...

    async def get_status(self, db: Session) -> ProviderStatus:
        ...

    async def lookup_interactions(
        self,
        db: Session,
        ingredient_identifiers: set[str],
    ) -> InteractionProviderResult:
        ...


class RxNormProvider:
    """Conservative product/ingredient matching through the NLM RxNorm API."""

    def __init__(
        self,
        *,
        base_url: str = _RXNORM_API_BASE_URL,
        timeout_seconds: float = 8,
    ) -> None:
        self._base_url = base_url.rstrip("/")
        self._timeout_seconds = timeout_seconds
        self._cache: dict[str, tuple[float, dict[str, Any]]] = {}
        self._request_lock = asyncio.Lock()
        self._last_request_at = 0.0

    @property
    def metadata(self) -> ProviderMetadata:
        return ProviderMetadata(
            provider_key="rxnorm",
            provider_name="U.S. National Library of Medicine RxNorm API",
            dataset_name="RxNorm",
            role="terminology",
            jurisdiction="United States",
            coverage_description=(
                "Normalized clinical drug terminology and product-to-ingredient "
                "relationships; it is not an interaction database."
            ),
            access_url="https://rxnav.nlm.nih.gov/RxNormAPIs.html",
            documentation_url=_RXNORM_API_DOCUMENTATION_URL,
            license_url=_RXNORM_API_TERMS_URL,
            license_summary=(
                "RxNorm API use is free under NLM terms; attribution is requested. "
                "Full release downloads have separate UMLS terms."
            ),
            structured_interactions=False,
        )

    async def get_status(self) -> ProviderStatus:
        try:
            response = await self._get_json("version.json")
            version = response.get("version")
            if not isinstance(version, str) or not version.strip():
                raise ProviderUnavailableError
            return ProviderStatus(
                metadata=self.metadata,
                status="available",
                dataset_version=version,
            )
        except ProviderUnavailableError:
            return ProviderStatus(
                metadata=self.metadata,
                status="unavailable",
                error_code="terminology_provider_unavailable",
            )

    async def lookup_medication(
        self,
        *,
        name: str,
        strength: str | None = None,
        dosage_form: str | None = None,
        route: str | None = None,
    ) -> IdentityLookupResult:
        query = name.strip()
        if not query:
            return IdentityLookupResult(
                status="unresolved",
                reason_code="empty_medication_name",
            )

        try:
            response = await self._get_json("drugs.json", {"name": query})
            version = await self._provider_version()
        except ProviderUnavailableError:
            return IdentityLookupResult(
                status="unavailable",
                reason_code="terminology_provider_unavailable",
            )

        candidates = self._extract_candidates(response, version)
        products = [
            item
            for item in candidates
            if item.term_type in {"SBD", "SCD"} and self._name_matches(query, item)
        ]
        exact_ingredients = [
            item
            for item in candidates
            if item.term_type == "IN"
            and _normalized_text(query) == _normalized_text(item.canonical_name)
        ]
        products = [
            item
            for item in products
            if self._qualifiers_match(
                item,
                strength=strength,
                dosage_form=dosage_form,
                route=route,
            )
        ]

        if len(products) == 1:
            try:
                enriched = await self._enrich_product(products[0], version)
            except ProviderUnavailableError:
                return IdentityLookupResult(
                    status="unavailable",
                    candidates=tuple(candidates[:20]),
                    provider_version=version,
                    reason_code="terminology_provider_unavailable",
                )
            if not enriched.ingredients:
                return IdentityLookupResult(
                    status="unresolved",
                    candidates=(enriched,),
                    provider_version=version,
                    reason_code="provider_ingredient_mapping_missing",
                )
            return IdentityLookupResult(
                status="resolved",
                identity=enriched,
                candidates=(enriched,),
                provider_version=version,
            )

        if not products and not strength and not dosage_form and not route:
            unique_ingredients = {
                item.provider_identifier: item for item in exact_ingredients
            }
            if len(unique_ingredients) == 1:
                ingredient = next(iter(unique_ingredients.values()))
                return IdentityLookupResult(
                    status="resolved",
                    identity=ingredient,
                    candidates=(ingredient,),
                    provider_version=version,
                )

        unresolved_candidates = products or candidates
        if unresolved_candidates:
            return IdentityLookupResult(
                status="ambiguous",
                candidates=tuple(unresolved_candidates[:20]),
                provider_version=version,
                reason_code="identity_requires_more_specific_product_details",
            )
        return IdentityLookupResult(
            status="unresolved",
            provider_version=version,
            reason_code="no_rxnorm_match",
        )

    async def lookup_ingredient(self, *, name: str) -> IngredientLookupResult:
        query = name.strip()
        if not query:
            return IngredientLookupResult(
                status="unresolved",
                reason_code="empty_allergy_description",
            )

        try:
            response = await self._get_json("drugs.json", {"name": query})
            version = await self._provider_version()
        except ProviderUnavailableError:
            return IngredientLookupResult(
                status="unavailable",
                reason_code="terminology_provider_unavailable",
            )

        exact_ingredients = {
            candidate.provider_identifier: candidate
            for candidate in self._extract_candidates(response, version)
            if candidate.term_type == "IN"
            and _normalized_text(query) == _normalized_text(candidate.canonical_name)
        }
        if len(exact_ingredients) == 1:
            return IngredientLookupResult(
                status="resolved",
                identity=next(iter(exact_ingredients.values())),
                provider_version=version,
            )
        if len(exact_ingredients) > 1:
            return IngredientLookupResult(
                status="ambiguous",
                provider_version=version,
                reason_code="multiple_exact_rxnorm_ingredients",
            )
        return IngredientLookupResult(
            status="unresolved",
            provider_version=version,
            reason_code="no_exact_rxnorm_ingredient",
        )

    async def _provider_version(self) -> str | None:
        try:
            response = await self._get_json("version.json")
        except ProviderUnavailableError:
            return None
        version = response.get("version")
        return version if isinstance(version, str) and version.strip() else None

    async def _get_json(
        self,
        path: str,
        params: dict[str, str] | None = None,
    ) -> dict[str, Any]:
        suffix = httpx.QueryParams(params or {}).__str__()
        cache_key = f"{path}?{suffix}"
        cached = self._cache.get(cache_key)
        if cached is not None and cached[0] > time.monotonic():
            return cached[1]

        async with self._request_lock:
            cached = self._cache.get(cache_key)
            if cached is not None and cached[0] > time.monotonic():
                return cached[1]
            wait = 0.05 - (time.monotonic() - self._last_request_at)
            if wait > 0:
                await asyncio.sleep(wait)
            try:
                async with httpx.AsyncClient(timeout=self._timeout_seconds) as client:
                    response = await client.get(
                        f"{self._base_url}/{path}",
                        params=params,
                    )
                    response.raise_for_status()
                    payload = response.json()
            except (httpx.HTTPError, ValueError):
                raise ProviderUnavailableError from None
            finally:
                self._last_request_at = time.monotonic()
            if not isinstance(payload, dict):
                raise ProviderUnavailableError

            now = time.monotonic()
            self._cache = {
                key: item for key, item in self._cache.items() if item[0] > now
            }
            if len(self._cache) >= 1000:
                self._cache.pop(next(iter(self._cache)))
            self._cache[cache_key] = (now + _RXNORM_CACHE_SECONDS, payload)
            return payload

    def _extract_candidates(
        self,
        response: dict[str, Any],
        version: str | None,
    ) -> list[NormalizedIdentity]:
        drug_group = response.get("drugGroup")
        concept_groups = (
            drug_group.get("conceptGroup") if isinstance(drug_group, dict) else None
        )
        candidates: dict[str, NormalizedIdentity] = {}
        if not isinstance(concept_groups, list):
            return []

        for group in concept_groups:
            if not isinstance(group, dict):
                continue
            properties = group.get("conceptProperties")
            if not isinstance(properties, list):
                continue
            for item in properties:
                if not isinstance(item, dict):
                    continue
                identifier = item.get("rxcui")
                term_type = item.get("tty")
                canonical_name = item.get("name")
                if (
                    not isinstance(identifier, str)
                    or not identifier.isdigit()
                    or term_type not in _RXNORM_SUPPORTED_TERMS
                    or not isinstance(canonical_name, str)
                    or not canonical_name.strip()
                    or item.get("suppress") == "Y"
                ):
                    continue
                identity = NormalizedIdentity(
                    provider_identifier=identifier,
                    canonical_name=canonical_name.strip(),
                    term_type=term_type,
                    brand_name=None,
                    generic_name=None,
                    strength=_extract_strength(canonical_name),
                    dosage_form=None,
                    route=None,
                    source_url=(f"{self._base_url}/rxcui/{identifier}/properties.json"),
                    provider_version=version,
                    ingredients=(),
                )
                candidates.setdefault(identifier, identity)
        return list(candidates.values())

    def _name_matches(self, query: str, candidate: NormalizedIdentity) -> bool:
        target = _normalized_text(query)
        if target in {
            _normalized_text(candidate.canonical_name),
            _normalized_text(_without_bracketed_brand(candidate.canonical_name)),
        }:
            return True
        brand = _bracketed_brand(candidate.canonical_name)
        if brand and target == _normalized_text(brand):
            return True
        generic = _generic_prefix(candidate.canonical_name)
        return bool(
            candidate.term_type == "SCD"
            and generic
            and target == _normalized_text(generic)
        )

    def _qualifiers_match(
        self,
        candidate: NormalizedIdentity,
        *,
        strength: str | None,
        dosage_form: str | None,
        route: str | None,
    ) -> bool:
        name = candidate.canonical_name
        if strength:
            requested_strengths = _strength_tokens(strength)
            candidate_strengths = _strength_tokens(name)
            if not requested_strengths or requested_strengths != candidate_strengths:
                return False
        if dosage_form and not _contains_token_phrase(name, dosage_form):
            return False
        if route and not _contains_token_phrase(name, route):
            return False
        return True

    async def _enrich_product(
        self,
        product: NormalizedIdentity,
        version: str | None,
    ) -> NormalizedIdentity:
        ingredients = await self.normalize_ingredients(product.provider_identifier)
        dosage_forms = await self._get_related(product.provider_identifier, "DF")
        brands = await self._get_related(product.provider_identifier, "BN")
        dosage_form = dosage_forms[0][1] if len(dosage_forms) == 1 else None
        brand_name = brands[0][1] if len(brands) == 1 else None
        generic_name = (
            ", ".join(ingredient.canonical_name for ingredient in ingredients)
            if ingredients
            else None
        )
        route = (
            dosage_form.split(maxsplit=1)[0].casefold()
            if dosage_form and " " in dosage_form
            else None
        )
        return NormalizedIdentity(
            provider_identifier=product.provider_identifier,
            canonical_name=product.canonical_name,
            term_type=product.term_type,
            brand_name=brand_name or _bracketed_brand(product.canonical_name),
            generic_name=generic_name,
            strength=product.strength,
            dosage_form=dosage_form,
            route=route,
            source_url=product.source_url,
            provider_version=version,
            ingredients=ingredients,
        )

    async def normalize_ingredients(
        self,
        provider_identifier: str,
    ) -> tuple[IngredientIdentity, ...]:
        if not provider_identifier.isdigit():
            return ()
        ingredient_data = await self._get_related(provider_identifier, "IN")
        return tuple(
            IngredientIdentity(
                provider_identifier=identifier,
                canonical_name=canonical_name,
            )
            for identifier, canonical_name in ingredient_data
        )

    async def _get_related(
        self,
        rxcui: str,
        term_type: str,
    ) -> list[tuple[str, str]]:
        response = await self._get_json(
            f"rxcui/{rxcui}/related.json",
            {"tty": term_type},
        )
        related_group = response.get("relatedGroup")
        groups = (
            related_group.get("conceptGroup")
            if isinstance(related_group, dict)
            else None
        )
        values: dict[str, str] = {}
        if not isinstance(groups, list):
            return []
        for group in groups:
            if not isinstance(group, dict):
                continue
            properties = group.get("conceptProperties")
            if not isinstance(properties, list):
                continue
            for item in properties:
                if not isinstance(item, dict):
                    continue
                identifier = item.get("rxcui")
                canonical_name = item.get("name")
                if (
                    isinstance(identifier, str)
                    and identifier.isdigit()
                    and isinstance(canonical_name, str)
                    and canonical_name.strip()
                ):
                    values[identifier] = canonical_name.strip()
        return list(values.items())


class PersistedInteractionProvider:
    @property
    def metadata(self) -> ProviderMetadata:
        return ProviderMetadata(
            provider_key=None,
            provider_name="No verified interaction provider configured",
            dataset_name=None,
            role="interactions",
            jurisdiction=None,
            coverage_description=(
                "No licensed or verified structured drug-interaction dataset is "
                "currently enabled."
            ),
            access_url=None,
            documentation_url=None,
            license_url=None,
            license_summary="A provider contract and permitted-use review are required.",
            structured_interactions=False,
        )

    async def get_status(self, db: Session) -> ProviderStatus:
        datasets = db.scalars(
            select(DrugDataProvider).where(
                DrugDataProvider.enabled.is_(True),
                DrugDataProvider.structured_interactions.is_(True),
            )
        ).all()
        available = [
            dataset
            for dataset in datasets
            if dataset.availability_status == "available" and dataset.dataset_version
        ]
        if available:
            versions = sorted(
                {
                    dataset.dataset_version
                    for dataset in available
                    if dataset.dataset_version
                }
            )
            return ProviderStatus(
                metadata=self.metadata,
                status="available",
                dataset_version=", ".join(versions),
            )
        error_code = (
            "interaction_dataset_unavailable"
            if datasets
            else "no_interaction_provider_configured"
        )
        return ProviderStatus(
            metadata=self.metadata,
            status="unavailable",
            error_code=error_code,
        )

    async def lookup_interactions(
        self,
        db: Session,
        ingredient_identifiers: set[str],
    ) -> InteractionProviderResult:
        status = await self.get_status(db)
        if status.status != "available":
            return InteractionProviderResult(
                status="unavailable",
                error_code=status.error_code,
            )

        datasets = db.scalars(
            select(DrugDataProvider).where(
                DrugDataProvider.enabled.is_(True),
                DrugDataProvider.structured_interactions.is_(True),
                DrugDataProvider.availability_status == "available",
                DrugDataProvider.dataset_version.is_not(None),
            )
        ).all()
        provider_keys = tuple(dataset.provider_key for dataset in datasets)
        versions = tuple(
            dataset.dataset_version
            for dataset in datasets
            if dataset.dataset_version is not None
        )
        identities = db.scalars(
            select(MedicationIdentity).where(
                MedicationIdentity.provider_key == "rxnorm",
                MedicationIdentity.provider_identifier.in_(ingredient_identifiers),
            )
        ).all()
        identity_id_by_identifier = {
            identity.provider_identifier: identity.id for identity in identities
        }
        ingredient_ids = set(identity_id_by_identifier.values())
        requested_pairs = {
            tuple(sorted((left, right)))
            for left in ingredient_ids
            for right in ingredient_ids
            if left != right
        }
        records: list[DrugInteractionRecord] = []
        if requested_pairs:
            candidates = db.scalars(
                select(DrugInteractionRecord).where(
                    DrugInteractionRecord.provider_key.in_(provider_keys),
                    or_(
                        DrugInteractionRecord.ingredient_a_id.in_(ingredient_ids),
                        DrugInteractionRecord.ingredient_b_id.in_(ingredient_ids),
                    ),
                )
            ).all()
            records = [
                record
                for record in candidates
                if tuple(sorted((record.ingredient_a_id, record.ingredient_b_id)))
                in requested_pairs
            ]
        return InteractionProviderResult(
            status="available",
            records=tuple(records),
            provider_keys=provider_keys,
            dataset_versions=versions,
        )


def _normalized_text(value: str) -> str:
    return re.sub(r"[^a-z0-9]+", "", value.casefold())


def _without_bracketed_brand(value: str) -> str:
    return re.sub(r"\s*\[[^\]]+\]\s*$", "", value).strip()


def _bracketed_brand(value: str) -> str | None:
    match = re.search(r"\[([^\]]+)\]\s*$", value)
    return match.group(1).strip() if match else None


def _generic_prefix(value: str) -> str | None:
    match = _STRENGTH_PATTERN.search(value)
    return value[: match.start()].strip() if match else None


def _strength_tokens(value: str) -> tuple[str, ...]:
    return tuple(
        re.sub(r"\s+", "", match.group(0)).casefold()
        for match in _STRENGTH_PATTERN.finditer(value)
    )


def _extract_strength(value: str) -> str | None:
    values = _strength_tokens(value)
    return " / ".join(values) if values else None


def _contains_token_phrase(value: str, phrase: str) -> bool:
    tokens = re.findall(r"[a-z0-9]+", value.casefold())
    phrase_tokens = re.findall(r"[a-z0-9]+", phrase.casefold())
    if not phrase_tokens or len(phrase_tokens) > len(tokens):
        return False
    return any(
        tokens[index : index + len(phrase_tokens)] == phrase_tokens
        for index in range(len(tokens) - len(phrase_tokens) + 1)
    )
