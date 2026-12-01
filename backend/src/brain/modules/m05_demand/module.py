from __future__ import annotations

from datetime import datetime
from typing import Any, cast
from zoneinfo import ZoneInfo

from sqlalchemy import insert

from brain.core.db import get_settings
from brain.core.scheduler import RunContext
from brain.modules.m05_demand import service
from brain.modules.m05_demand.config_schema import DemandConfig
from brain.modules.m05_demand.models import dp_demand_forecast


class Module:
    def run(self, ctx: RunContext) -> dict[str, Any]:
        cfg = cast(DemandConfig, ctx.config) if ctx.config is not None else DemandConfig()
        today = datetime.now(ZoneInfo(get_settings().tz)).date()
        with ctx.engine.begin() as conn:
            rows = service.compute_forecast(conn, cfg, today)
            if rows:
                conn.execute(insert(dp_demand_forecast), [{**r, "run_id": ctx.run_id} for r in rows])
        statuses = {s: sum(1 for r in rows if r["status"] == s) for s in {r["status"] for r in rows}}
        return {"rows": len(rows), "by_status": statuses}
