from collections.abc import Generator
from pathlib import Path
import sqlite3
import stat

from sqlalchemy import create_engine, event
from sqlalchemy.engine import Engine
from sqlalchemy.engine import make_url
from sqlalchemy.orm import Session, sessionmaker

from app.config import settings


def _enable_sqlite_foreign_keys(
    dbapi_connection: sqlite3.Connection, _: object
) -> None:
    cursor = dbapi_connection.cursor()
    try:
        cursor.execute("PRAGMA foreign_keys=ON")
    finally:
        cursor.close()


def _restrict_sqlite_permissions(
    database_path: Path,
    private_directory: Path | None,
) -> None:
    if private_directory is not None:
        private_root = private_directory.expanduser().resolve()
        if database_path.is_relative_to(private_root):
            database_path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    try:
        database_stat = database_path.stat(follow_symlinks=False)
    except FileNotFoundError:
        return
    if stat.S_ISREG(database_stat.st_mode):
        database_path.chmod(0o600)


def create_database_engine(
    database_url: str,
    *,
    private_directory: Path | None = None,
) -> Engine:
    url = make_url(database_url)
    connect_args: dict[str, object] = {}
    sqlite_database_path: Path | None = None
    if url.get_backend_name() == "sqlite":
        connect_args["check_same_thread"] = False
        if url.database not in (None, "", ":memory:"):
            database_path = Path(url.database).expanduser()
            if not database_path.is_absolute():
                database_path = Path.cwd() / database_path
            database_path = database_path.resolve()
            if private_directory is not None:
                _restrict_sqlite_permissions(database_path, private_directory)
            url = url.set(database=str(database_path))
            sqlite_database_path = database_path

    database_engine = create_engine(url, connect_args=connect_args)
    if url.get_backend_name() == "sqlite":
        event.listen(database_engine, "connect", _enable_sqlite_foreign_keys)
        if sqlite_database_path is not None and private_directory is not None:
            event.listen(
                database_engine,
                "connect",
                lambda _connection, _record: _restrict_sqlite_permissions(
                    sqlite_database_path,
                    private_directory,
                ),
            )
    return database_engine


engine = create_database_engine(
    settings.database_url,
    private_directory=settings.data_directory,
)
SessionLocal = sessionmaker(bind=engine, autocommit=False, autoflush=False)


def get_db() -> Generator[Session, None, None]:
    database = SessionLocal()
    try:
        yield database
    finally:
        database.close()
