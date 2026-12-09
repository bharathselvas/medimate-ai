import os
from pathlib import Path
import subprocess
import sys
import tempfile

from sqlalchemy import create_engine, text


def test_chat_migration_preserves_existing_data_and_foreign_keys():
    backend_dir = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory() as temporary_directory:
        database_path = Path(temporary_directory) / "migration.db"
        environment = os.environ.copy()
        environment["DATABASE_URL"] = f"sqlite:///{database_path}"

        subprocess.run(
            [
                sys.executable,
                "-m",
                "alembic",
                "upgrade",
                "a6a91673cf51",
            ],
            cwd=backend_dir,
            env=environment,
            check=True,
            capture_output=True,
            text=True,
        )
        engine = create_engine(f"sqlite:///{database_path}")
        with engine.begin() as connection:
            connection.execute(
                text(
                    "INSERT INTO chat_sessions "
                    "(title, created_at, updated_at, is_active) "
                    "VALUES ('Existing conversation', "
                    "'2026-01-01 00:00:00', '2026-01-01 00:00:00', 1)"
                )
            )
            session_id = connection.execute(
                text("SELECT id FROM chat_sessions")
            ).scalar_one()
            connection.execute(
                text(
                    "INSERT INTO chat_messages "
                    "(session_id, role, content, created_at, processing_status) "
                    "VALUES (:session_id, 'user', 'Existing message', "
                    "'2026-01-01 00:00:00', 'completed')"
                ),
                {"session_id": session_id},
            )
        engine.dispose()

        subprocess.run(
            [
                sys.executable,
                "-m",
                "alembic",
                "upgrade",
                "205329e13b2f",
            ],
            cwd=backend_dir,
            env=environment,
            check=True,
            capture_output=True,
            text=True,
        )
        engine = create_engine(f"sqlite:///{database_path}")
        with engine.begin() as connection:
            connection.execute(
                text(
                    "INSERT INTO allergies "
                    "(name, reaction, severity, notes, created_at, updated_at) "
                    "VALUES ('Existing allergy', NULL, NULL, NULL, "
                    "'2026-01-01 00:00:00', '2026-01-01 00:00:00')"
                )
            )
        engine.dispose()

        subprocess.run(
            [sys.executable, "-m", "alembic", "upgrade", "head"],
            cwd=backend_dir,
            env=environment,
            check=True,
            capture_output=True,
            text=True,
        )
        subprocess.run(
            [sys.executable, "-m", "alembic", "check"],
            cwd=backend_dir,
            env=environment,
            check=True,
            capture_output=True,
            text=True,
        )
        engine = create_engine(f"sqlite:///{database_path}")
        with engine.connect() as connection:
            assert (
                connection.execute(text("SELECT name FROM allergies")).scalar_one()
                == "Existing allergy"
            )
            tables = {
                row[0]
                for row in connection.execute(
                    text("SELECT name FROM sqlite_master " "WHERE type='table'")
                )
            }
            assert {"chat_sessions", "chat_messages"} <= tables
            assert {
                "medication_identities",
                "medication_identity_ingredients",
                "medication_identity_resolutions",
                "drug_data_providers",
                "drug_interaction_records",
            } <= tables
            assert connection.execute(text("PRAGMA foreign_key_check")).all() == []
            existing_message = connection.execute(
                text(
                    "SELECT content, source_references, rag_performed, "
                    "knowledge_found FROM chat_messages"
                )
            ).one()
            assert existing_message == ("Existing message", None, 0, 0)
            provider = connection.execute(
                text(
                    "SELECT dataset_name, structured_interactions, enabled "
                    "FROM drug_data_providers WHERE provider_key = 'rxnorm'"
                )
            ).one()
            assert provider == ("RxNorm", 0, 0)
            assert (
                connection.execute(
                    text("SELECT COUNT(*) FROM drug_interaction_records")
                ).scalar_one()
                == 0
            )
        engine.dispose()
