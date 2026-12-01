from __future__ import annotations

import logging
import uuid
from collections.abc import Callable
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Any

from apscheduler.executors.pool import ThreadPoolExecutor
from apscheduler.schedulers.background import BackgroundScheduler
from apscheduler.triggers.cron import CronTrigger
from sqlalchemy import Engine, insert, update

from brain.core.config_plane import ConfigPlane, ModuleConfig
from brain.core.db import model_runs, module_state
from brain.core.registry import Registry

log = logging.getLogger("brain.scheduler")


@dataclass
class RunContext:
    engine: Engine
    config: ModuleConfig | None
    run_id: uuid.UUID
    config_version: int
    registry: Registry | None = None
    plane: ConfigPlane | None = None


def parse_schedule(spec: str, tz: str) -> CronTrigger | None:
    """'manual' -> None; 'daily HH:MM'; oppure cron a 5 campi."""
    spec = spec.strip()
    if spec == "manual":
        return None
    if spec.startswith("daily "):
        hh, mm = spec.split(" ", 1)[1].split(":")
        return CronTrigger(hour=int(hh), minute=int(mm), timezone=tz)
    return CronTrigger.from_crontab(spec, timezone=tz)


def _now() -> datetime:
    return datetime.now(timezone.utc)


def make_runner(engine: Engine, registry: Registry, plane: ConfigPlane) -> Callable[[str], None]:
    def run(module_id: str) -> None:
        st = registry.status.get(module_id)
        if st is None or not st.enabled:
            return
        cls = registry.import_module_class(module_id)
        if cls is None:
            return
        info = registry.modules[module_id]
        run_id, started = uuid.uuid4(), _now()
        cfg_version = plane.config_version()
        with engine.begin() as c:
            c.execute(insert(model_runs).values(
                id=run_id, module_id=module_id, started_at=started, status="running",
                config_version=cfg_version, module_version=info.manifest.version))
        status, health, detail, summary = "ok", "ok", None, None
        try:
            cfg = plane.snapshot(module_id) if info.manifest.config_schema else None
            result: Any = cls().run(RunContext(engine, cfg, run_id, cfg_version, registry, plane))
            summary = result if isinstance(result, dict) else None
        except Exception as e:  # il job non deve mai far cadere lo scheduler
            log.exception("run fallito: %s", module_id)
            status, health, detail, summary = "error", "errore", str(e), {"error": str(e)}
        with engine.begin() as c:
            c.execute(update(model_runs).where(model_runs.c.id == run_id).values(
                finished_at=_now(), status=status, summary=summary))
            c.execute(update(module_state).where(module_state.c.module_id == module_id).values(
                last_run_at=_now(), health=health, health_detail=detail))

    return run


class Scheduler:
    """APScheduler in-process, una sola corsia (un job alla volta)."""

    def __init__(self, tz: str) -> None:
        self.tz = tz
        self._s = BackgroundScheduler(
            timezone=tz,
            executors={"default": ThreadPoolExecutor(1)},
            job_defaults={"coalesce": True, "max_instances": 1, "misfire_grace_time": 3600},
        )
        self._runner: Callable[[str], None] | None = None

    def sync(self, registry: Registry, runner: Callable[[str], None]) -> None:
        self._runner = runner
        self._s.remove_all_jobs()
        for mid, info in registry.modules.items():
            trigger = parse_schedule(info.manifest.schedule, self.tz)
            if trigger is not None:
                self._s.add_job(runner, trigger, args=[mid], id=mid, replace_existing=True)

    def run_now(self, module_id: str) -> None:
        if self._runner is None:
            raise RuntimeError("scheduler non sincronizzato")
        self._runner(module_id)

    def start(self) -> None:
        self._s.start()

    def shutdown(self) -> None:
        if self._s.running:
            self._s.shutdown(wait=False)