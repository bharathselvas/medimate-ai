from fastapi.testclient import TestClient
from sqlalchemy import text
from sqlalchemy.orm import Session, sessionmaker

from app.config import Settings
from app.database import session as database_session
from app.database.session import create_database_engine, get_db
from app.main import API_VERSION, create_app


def test_application_starts_and_health_is_ok() -> None:
    application = create_app(Settings(_env_file=None, gemini_api_key=None))

    with TestClient(application) as client:
        response = client.get("/health")

    assert response.status_code == 200
    assert response.json() == {
        "status": "ok",
        "app_name": "MediMate AI API",
        "version": API_VERSION,
    }


def test_missing_gemini_key_does_not_prevent_startup() -> None:
    application = create_app(Settings(_env_file=None, gemini_api_key=None))

    with TestClient(application) as client:
        assert client.get("/health").status_code == 200


def test_database_session_can_be_initialized(tmp_path, monkeypatch) -> None:
    database_engine = create_database_engine(
        f"sqlite:///{tmp_path / 'session_test.db'}"
    )
    test_session_factory = sessionmaker(bind=database_engine)
    monkeypatch.setattr(database_session, "SessionLocal", test_session_factory)

    database_dependency = get_db()
    database = next(database_dependency)
    try:
        assert isinstance(database, Session)
        assert database.execute(text("SELECT 1")).scalar_one() == 1
    finally:
        database_dependency.close()
        database_engine.dispose()
