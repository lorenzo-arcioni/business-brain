from __future__ import annotations

from typing import Any, cast

from sqlalchemy import insert

from brain.common.timeutils import utc_now
from brain.common.types import Recommendation
from brain.core.scheduler import RunContext
from brain.modules.m03_funnel import recommenders, service
from brain.modules.m03_funnel.config_schema import FunnelConfig
from brain.modules.m03_funnel.models import dp_funnel_rates


def _cfg(ctx: RunContext) -> FunnelConfig:
    return cast(FunnelConfig, ctx.config) if ctx.config is not None else FunnelConfig()


class Module:
    def run(self, ctx: RunContext) -> dict[str, Any]:
        with ctx.engine.begin() as conn:
            rows = service.compute_rates(service.load_leads(conn), _cfg(ctx), utc_now())
            if rows:
                conn.execute(insert(dp_funnel_rates), [{**r, "run_id": ctx.run_id} for r in rows])
        return {"rows": len(rows)}

    def recommend(self, ctx: RunContext) -> list[Recommendation]:
        with ctx.engine.connect() as conn:
            return recommenders.lead_stale(conn, _cfg(ctx), utc_now())
