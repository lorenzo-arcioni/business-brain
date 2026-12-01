from __future__ import annotations

from typing import Any

import pytest
from cryptography.fernet import Fernet
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.pool import StaticPool

import brain.modules.m02_crm.models  # noqa: F401  (registra le tabelle prima di create_all)
from brain.core.db import metadata
from brain.main import DEFAULT_DIR, create_app

P = "/api/M02_crm"


@pytest.fixture
def engine():
    e = create_engine("sqlite://", poolclass=StaticPool, connect_args={"check_same_thread": False})
    metadata.create_all(e)
    yield e
    e.dispose()


@pytest.fixture
def client(engine):
    app = create_app(engine=engine, modules_dir=DEFAULT_DIR, package="brain.modules", start_scheduler=False)
    app.state.fernet = Fernet(Fernet.generate_key())
    return TestClient(app)


class Mk:
    def __init__(self, c: TestClient) -> None:
        self.c = c

    def person(self, name: str = "Mario Rossi", **kw: Any) -> dict[str, Any]:
        r = self.c.post(f"{P}/people", json={"name": name, "email": "m@example.it", "phone": "3331234567", **kw})
        assert r.status_code == 201, r.text
        return r.json()

    def student(self, segment: str = "univ_python") -> dict[str, Any]:
        p = self.person()
        r = self.c.post(f"{P}/students", json={"person_id": p["id"], "segment_code": segment})
        assert r.status_code == 201, r.text
        return r.json()

    def lesson(self, parts: list[tuple[dict[str, Any], float]], *, minutes: int = 60, fmt: str = "gruppo",
               segment: str = "univ_python", starts: str = "2026-12-07T10:00:00+01:00") -> dict[str, Any]:
        body = {"starts_at": starts, "duration_min": minutes, "segment_code": segment, "format_code": fmt,
                "participants": [{"student_id": s["id"], "price_eur": p} for s, p in parts]}
        r = self.c.post(f"{P}/lessons", json=body)
        assert r.status_code == 201, r.text
        return r.json()


@pytest.fixture
def mk(client):
    return Mk(client)
