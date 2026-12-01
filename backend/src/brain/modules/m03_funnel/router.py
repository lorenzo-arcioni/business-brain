from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Request

from brain.common.timeutils import utc_now
from brain.modules.m03_funnel import recommenders, service

router = APIRouter(tags=["funnel"])


@router.get("/rates")
def get_rates(request: Request) -> Any:
    with request.app.state.engine.connect() as conn:
        return service.read_rates(conn)


@router.get("/stale")
def get_stale(request: Request) -> Any:
    cfg = request.app.state.plane.snapshot(service.MODULE_ID)
    with request.app.state.engine.connect() as conn:
        return [r.model_dump(mode="json") for r in recommenders.lead_stale(conn, cfg, utc_now())]
