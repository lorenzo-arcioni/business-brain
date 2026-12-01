from __future__ import annotations

from datetime import date, datetime, timedelta
from typing import Any
from zoneinfo import ZoneInfo

from fastapi import APIRouter, HTTPException, Query, Request

from brain.core.db import get_settings
from brain.modules.m08_capacity import service
from brain.modules.m08_capacity.schemas import QuickIn

router = APIRouter(tags=["capacity"])
MODULE_ID = "M08_capacity"


def _tz() -> ZoneInfo:
    return ZoneInfo(get_settings().tz)


@router.post("/time-logs/quick")
def post_quick(body: QuickIn, request: Request) -> Any:
    day = body.log_on or datetime.now(_tz()).date()
    try:
        with request.app.state.engine.begin() as conn:
            service.save_quick(conn, day, body.hours, body.energy, body.note)
    except service.InvalidInput as e:
        raise HTTPException(422, str(e)) from e
    with request.app.state.engine.connect() as conn:
        return service.list_logs(conn, day, day)


@router.get("/time-logs")
def get_time_logs(request: Request, date_from: date | None = Query(None, alias="from"),
                  date_to: date | None = Query(None, alias="to")) -> Any:
    end = date_to or datetime.now(_tz()).date()
    with request.app.state.engine.connect() as conn:
        return service.list_logs(conn, date_from or end - timedelta(days=6), end)


@router.get("/plan")
def get_plan(request: Request, on: date | None = None) -> Any:
    cfg = request.app.state.plane.snapshot(MODULE_ID)
    tz = _tz()
    with request.app.state.engine.connect() as conn:
        return service.build_plan(conn, cfg, on or datetime.now(tz).date(), tz)
