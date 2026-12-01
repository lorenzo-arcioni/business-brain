from pathlib import Path
from typing import Any

import pytest
import yaml
from sqlalchemy import create_engine
from sqlalchemy.pool import StaticPool

from brain.core.db import metadata
from brain.main import create_app


@pytest.fixture
def engine():
    e = create_engine(
        "sqlite://", poolclass=StaticPool, connect_args={"check_same_thread": False}
    )
    metadata.create_all(e)
    yield e
    e.dispose()


class Mods:
    """Crea moduli finti (solo module.yaml e, se serve, config_schema.py)."""

    def __init__(self, root: Path) -> None:
        self.root = root

    def add(self, mid: str, *, depends_on=(), provides=(), consumes=(), tables=(),
            config: str | None = None, ui: bool = True) -> "Mods":
        d = self.root / mid.lower()
        d.mkdir(parents=True, exist_ok=True)
        manifest: dict[str, Any] = {
            "id": mid, "name": mid, "version": "0.1.0", "layer": "model",
            "depends_on": list(depends_on), "provides": list(provides),
            "consumes": list(consumes), "tables_owned": list(tables),
            "schedule": "manual", "feature_flag": f"modules.{mid}.enabled",
        }
        if ui:
            manifest["ui"] = {"route": "/" + mid.lower(), "label": mid, "order": 10}
        if config:
            (d / "config_schema.py").write_text(config, encoding="utf-8")
            manifest["config_schema"] = "config_schema.py"
        (d / "module.yaml").write_text(yaml.safe_dump(manifest), encoding="utf-8")
        return self


@pytest.fixture
def mods(tmp_path: Path) -> Mods:
    return Mods(tmp_path / "modules")


@pytest.fixture
def build(engine, mods):
    def _build():
        return create_app(
            engine=engine, modules_dir=mods.root, package=None, start_scheduler=False
        )

    return _build