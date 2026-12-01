from __future__ import annotations

from typing import Any, cast

from sqlalchemy import insert

from brain.common.types import Recommendation
from brain.core.scheduler import RunContext
from brain.modules.m09_fiscal import recommenders, service
from brain.modules.m09_fiscal.config_schema import FiscalConfig
from brain.modules.m09_fiscal.models import dp_fiscal_projection


def _cfg(ctx: RunContext) -> FiscalConfig:
    return cast(FiscalConfig, ctx.config) if ctx.config is not None else FiscalConfig()


class Module:
    def run(self, ctx: RunContext) -> dict[str, Any]:
        with ctx.engine.begin() as conn:
            p = service.build_projection(conn, _cfg(ctx), service.local_today())
            conn.execute(insert(dp_fiscal_projection).values(
                run_id=ctx.run_id, year=p["year"], collected_eur=p["collected_eur"],
                projected_eur=p["projected_eur"], reserve_eur=p["reserve_eur"], thresholds=p["thresholds"],
                status=p["status"]))
        return {"year": p["year"], "collected_eur": p["collected_eur"], "status": p["status"]}

    def recommend(self, ctx: RunContext) -> list[Recommendation]:
        cfg = _cfg(ctx)
        with ctx.engine.connect() as conn:
            return recommenders.fiscal_recommendations(service.build_projection(conn, cfg, service.local_today()), cfg)
