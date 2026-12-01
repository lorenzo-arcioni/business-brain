from __future__ import annotations

from typing import Any, cast

from fastapi import APIRouter, HTTPException, Request
from sqlalchemy import select

from brain.core.db import model_runs
from brain.core.registry import Registry
from brain.core.scheduler import make_runner

router = APIRouter(prefix="/api/modules", tags=["modules"])


@router.post("/{module_id}/run")
def run_module(module_id: str, request: Request) -> dict[str, Any]:
    """Esegue subito il job del modulo e riporta l'esito dell'ultimo model_run."""
    reg = cast(Registry, request.app.state.registry)
    if module_id not in reg.modules:
        raise HTTPException(404, f"Modulo sconosciuto: {module_id}")
    if not reg.status[module_id].enabled:
        raise HTTPException(503, f"Modulo {module_id} disattivato")
    engine = request.app.state.engine
    make_runner(engine, reg, request.app.state.plane)(module_id)
    with engine.connect() as c:
        r = c.execute(
            select(model_runs).where(model_runs.c.module_id == module_id)
            .order_by(model_runs.c.started_at.desc()).limit(1)
        ).mappings().first()
    if r is None:
        raise HTTPException(404, f"Il modulo {module_id} non ha un job eseguibile")
    return {
        "module_id": module_id, "run_id": str(r["id"]), "status": r["status"],
        "started_at": r["started_at"].isoformat() if r["started_at"] else None,
        "finished_at": r["finished_at"].isoformat() if r["finished_at"] else None,
        "config_version": r["config_version"], "summary": r["summary"],
    }
