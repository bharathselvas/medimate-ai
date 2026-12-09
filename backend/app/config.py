from pathlib import Path

from pydantic import Field, SecretStr, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

DEFAULT_DATA_DIRECTORY = Path.home() / ".local" / "share" / "medimate-ai"
_DEFAULT_DATABASE_URL = (
    f"sqlite:///{(DEFAULT_DATA_DIRECTORY / 'medimate.db').as_posix()}"
)


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=".env",
        env_ignore_empty=True,
        extra="ignore",
        case_sensitive=False,
    )

    app_name: str = "MediMate AI API"
    app_env: str = "development"
    api_host: str = "127.0.0.1"
    api_port: int = 8000
    database_url: str = _DEFAULT_DATABASE_URL
    data_directory: Path = DEFAULT_DATA_DIRECTORY
    cors_origins: list[str] = Field(default_factory=list)
    gemini_api_key: SecretStr | None = Field(default=None, repr=False)
    gemini_model: str = "gemini-3.5-flash-lite"
    gemini_embedding_model: str = "gemini-embedding-001"
    gemini_request_timeout_seconds: float = Field(default=45, ge=0.05, le=180)
    rxnorm_api_base_url: str = "https://rxnav.nlm.nih.gov/REST"
    rxnorm_api_timeout_seconds: float = Field(default=8, ge=0.1, le=60)
    chat_rate_limit_requests_per_minute: int = Field(default=20, ge=1, le=300)
    knowledge_chunk_size: int = Field(default=1400, ge=300, le=4000)
    knowledge_chunk_overlap: int = Field(default=200, ge=0, le=1000)
    knowledge_embedding_batch_size: int = Field(default=16, ge=1, le=100)
    knowledge_max_document_bytes: int = Field(
        default=20 * 1024 * 1024, ge=1024, le=50 * 1024 * 1024
    )
    knowledge_retrieval_top_k: int = Field(default=5, ge=1, le=20)
    knowledge_retrieval_min_similarity: float = Field(default=0.65, ge=0, le=1)

    @model_validator(mode="after")
    def validate_knowledge_chunk_settings(self) -> "Settings":
        if self.knowledge_chunk_overlap >= self.knowledge_chunk_size:
            raise ValueError(
                "KNOWLEDGE_CHUNK_OVERLAP must be smaller than KNOWLEDGE_CHUNK_SIZE"
            )
        return self


settings = Settings()
