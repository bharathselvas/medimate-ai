#!/usr/bin/env python3
"""Ingest a public document from the trusted source allowlist."""

import argparse
import asyncio
from datetime import date
from pathlib import Path
import sys

BACKEND_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(BACKEND_DIR))

from app.config import settings  # noqa: E402
from app.database.session import SessionLocal, engine  # noqa: E402
from app.services.errors import (  # noqa: E402
    GeminiError,
    KnowledgeDocumentError,
    KnowledgeVectorStoreError,
)
from app.services.gemini import GeminiService  # noqa: E402
from app.services.knowledge import KnowledgeIngestionService  # noqa: E402
from app.services.knowledge_vectors import KnowledgeVectorStore  # noqa: E402


def _arguments() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--url", help="HTTPS URL on an approved medical domain")
    source.add_argument("--file", type=Path, help="Local PDF, TXT, or Markdown file")
    parser.add_argument(
        "--source-url",
        help="Verified public source URL required when using --file",
    )
    parser.add_argument(
        "--title",
        help="Verified document title when local PDF metadata has no title",
    )
    parser.add_argument(
        "--publication-date",
        type=date.fromisoformat,
        help="Verified publication/update date in YYYY-MM-DD format",
    )
    return parser.parse_args()


async def _run() -> int:
    args = _arguments()
    if args.file is not None and not args.source_url:
        print("--source-url is required with --file")
        return 2
    if args.url is not None and any(
        value is not None
        for value in (args.source_url, args.title, args.publication_date)
    ):
        print("Local document metadata options cannot be used with --url")
        return 2

    gemini_service = GeminiService(settings)
    try:
        await gemini_service.startup()
        service = KnowledgeIngestionService(
            settings,
            gemini_service,
            KnowledgeVectorStore(settings.data_directory),
        )
        with SessionLocal() as db:
            if args.url is not None:
                result = await service.ingest_url(db, args.url)
            else:
                result = await service.ingest_local_file(
                    db,
                    args.file,
                    source_url=args.source_url,
                    title=args.title,
                    publication_date=args.publication_date,
                )
        document = result.document
        print(f"Document ID: {document.id}")
        print(f"Title: {document.title}")
        print(f"Publisher: {document.publisher}")
        print(f"Jurisdiction: {document.jurisdiction}")
        print(f"Source URL: {document.source_url}")
        print(f"Status: {document.ingestion_status}")
        print(f"Chunks: {document.chunk_count}")
        print(f"New embeddings: {result.chunks_embedded}")
        print(f"Cached embeddings reused: {result.embeddings_reused}")
        if result.already_indexed:
            print("Document content and embedding model were already indexed.")
        return 0
    except (
        GeminiError,
        KnowledgeDocumentError,
        KnowledgeVectorStoreError,
    ) as error:
        code = getattr(
            error,
            "error_code",
            getattr(error, "safe_code", "vector_store_failed"),
        )
        print(f"Ingestion failed ({code}): {error}")
        return 1
    finally:
        await gemini_service.close()
        engine.dispose()


if __name__ == "__main__":
    raise SystemExit(asyncio.run(_run()))
