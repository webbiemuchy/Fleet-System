import pytest

from app.core.config import Settings


@pytest.mark.parametrize(
    ("database_url", "expected"),
    [
        (
            "postgres://user:password@db.example.com:5432/fleet",
            "postgresql+psycopg://user:password@db.example.com:5432/fleet",
        ),
        (
            "postgresql://user:password@db.example.com:5432/fleet",
            "postgresql+psycopg://user:password@db.example.com:5432/fleet",
        ),
        (
            "postgresql+psycopg://user:password@db.example.com:5432/fleet",
            "postgresql+psycopg://user:password@db.example.com:5432/fleet",
        ),
    ],
)
def test_database_url_uses_installed_psycopg_driver(database_url, expected):
    assert Settings(database_url=database_url).database_url == expected
