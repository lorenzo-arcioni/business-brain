from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Request

from brain.modules.m09_fiscal import service

router = APIRouter(tags=["fiscal"])


@router.get("/projection")
def get_projection(request: Request) -> Any:
    """Calcolo al momento con la configurazione attuale."""
    cfg = request.app.state.plane.snapshot(service.MODULE_ID)
    with request.app.state.engine.connect() as conn:
        return service.build_projection(conn, cfg, service.local_today())


@router.get("/snapshot")
def get_snapshot(request: Request) -> Any:
    """Ultimo prodotto-dati salvato dal job."""
    with request.app.state.engine.connect() as conn:
        return service.read_snapshot(conn)
