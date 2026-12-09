#!/usr/bin/env python3
"""Verify that the configured Gemini Embeddings API generates a real vector."""

import asyncio
from pathlib import Path
import sys

BACKEND_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(BACKEND_DIR))

from app.config import Settings  # noqa: E402
from app.services.errors import GeminiError  # noqa: E402
from app.services.gemini import GeminiService  # noqa: E402

_SYNTHETIC_TEXT = (
    "Synthetic connectivity check: a reference document has sections and a title."
)


async def _run() -> int:
    app_settings = Settings(_env_file=BACKEND_DIR / ".env")
    secret = app_settings.gemini_api_key
    api_key = secret.get_secret_value().strip() if secret else ""
    if not api_key or api_key.casefold() in {
        "your-gemini-api-key",
        "your_api_key",
        "replace-me",
        "changeme",
    }:
        print("GEMINI_API_KEY is not configured; no request was made.")
        return 2

    service = GeminiService(app_settings)
    try:
        await service.startup()
        vectors = await service.embed_texts(
            [_SYNTHETIC_TEXT],
            task_type="RETRIEVAL_QUERY",
            batch_size=1,
        )
        if not vectors or not vectors[0]:
            print("No real embedding was returned.")
            return 1
        print("Real Gemini embedding generated successfully.")
        print(f"Embedding model: {app_settings.gemini_embedding_model}")
        print(f"Embedding dimensions: {len(vectors[0])}")
        return 0
    except GeminiError as error:
        print(f"Embedding request failed ({error.error_code}): {str(error)}")
        return 1
    finally:
        await service.close()


if __name__ == "__main__":
    raise SystemExit(asyncio.run(_run()))
