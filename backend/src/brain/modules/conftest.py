"""Fixture condivise dai test dei moduli: DB SQLite con le tabelle di tutti i moduli e app reale."""
from __future__ import annotations

import importlib
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.pool import StaticPool

import brain.modules
from brain.core.db import metadata
from brain.main import create_app

MODULES_DIR = Path(brain.modules.__file__).parent


@pytest.fixture
def db():
    for p in sorted(MODULES_DIR.glob("*/models.py")):
        importlib.import_module(f"brain.modules.{p.parent.name}.models")
    e = create_engine("sqlite://", poolclass=StaticPool, connect_args={"check_same_thread": False})
    metadata.create_all(e)
    yield e
    e.dispose()


@pytest.fixture
def app_client(db):
    app = create_app(engine=db, modules_dir=MODULES_DIR, package="brain.modules", start_scheduler=False)
    return TestClient(app)
