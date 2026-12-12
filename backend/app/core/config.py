from pydantic import Field, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    database_url: str = "postgresql+psycopg://fleetwise:fleetwise@localhost:5432/fleetwise"
    cors_origins: str = "http://localhost:5000,http://localhost:5001,http://localhost:5173,http://127.0.0.1:5000"
    jwt_secret: str = Field(
        default="local-development-only-change-this-secret-before-deploying",
        min_length=32,
    )
    smtp_host: str = ""
    smtp_port: int = 587
    smtp_username: str = ""
    smtp_password: str = ""
    smtp_from_email: str = ""
    smtp_starttls: bool = True

    @field_validator("database_url")
    @classmethod
    def use_psycopg_driver(cls, value: str) -> str:
        for prefix in ("postgres://", "postgresql://"):
            if value.startswith(prefix):
                return "postgresql+psycopg://" + value[len(prefix) :]
        return value

    model_config = SettingsConfigDict(env_file=".env", extra="ignore")


settings = Settings()
