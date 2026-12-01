from __future__ import annotations

from datetime import datetime
from typing import Any, cast
from zoneinfo import ZoneInfo

from sqlalchemy import insert

from brain.common.types import Recommendation
from brain.core.db import get_settings
from brain.core.scheduler import RunContext
from brain.modules.m08_capacity import recommenders, service
from brain.modules.m08_capacity.config_schema import CapacityConfig
from brain.modules.m08_capacity.models import dp_capacity_plan

NOTES = {"lesson_teach": "ore di lezione programmate", "lesson_prep": "preparazione",
         "admin_comms": "amministrazione", "content": "contenuti (aggregato)"}


def _setup(ctx: RunContext) -> tuple[CapacityConfig, ZoneInfo]:
    cfg = cast(CapacityConfig, ctx.config) if ctx.config is not None else CapacityConfig()
    return cfg, ZoneInfo(get_settings().tz)


class Module:
    def run(self, ctx: RunContext) -> dict[str, Any]:
        cfg, tz = _setup(ctx)
        with ctx.engine.begin() as conn:
            plan = service.build_plan(conn, cfg, datetime.now(tz).date(), tz)
            conn.execute(insert(dp_capacity_plan), [
                {"run_id": ctx.run_id, "plan_on": plan["plan_on"], "category_code": k, "hours": v,
                 "note": NOTES[k]} for k, v in plan["hours"].items()])
        return {"plan_on": plan["plan_on"].isoformat(), "total_h": plan["total_h"], "alerts": plan["alerts"]}

    def recommend(self, ctx: RunContext) -> list[Recommendation]:
        cfg, tz = _setup(ctx)
        with ctx.engine.connect() as conn:
            return recommenders.recommendations(service.build_plan(conn, cfg, datetime.now(tz).date(), tz), cfg)
