from fastapi.testclient import TestClient
import pytest
from sqlalchemy.orm import sessionmaker

from app.config import Settings
from app.database.base import Base
from app.database.session import create_database_engine, get_db
from app.main import create_app


@pytest.fixture
def api_context(tmp_path):
    database_engine = create_database_engine(f"sqlite:///{tmp_path / 'api_test.db'}")
    Base.metadata.create_all(database_engine)
    test_session_factory = sessionmaker(
        bind=database_engine, autoflush=False, expire_on_commit=False
    )

    def override_get_db():
        with test_session_factory() as session:
            yield session

    application = create_app(
        Settings(
            _env_file=None,
            gemini_api_key=None,
            data_directory=tmp_path / "app_data",
        )
    )
    application.dependency_overrides[get_db] = override_get_db
    try:
        with TestClient(application, raise_server_exceptions=False) as client:
            yield client, test_session_factory
    finally:
        application.dependency_overrides.clear()
        database_engine.dispose()
