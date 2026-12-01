from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Request

from brain.modules.m05_demand import service

router = APIRouter(tags=["demand"])


@router.get("/forecast")
def get_forecast(request: Request) -> Any:
    with request.app.state.engine.connect() as conn:
        return service.read_forecast(conn)
