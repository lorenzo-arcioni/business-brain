from __future__ import annotations

from typing import Any, cast

from brain.common.timeutils import utc_now
from brain.core.scheduler import RunContext
from brain.modules.m12_recommender import collect, service
from brain.modules.m12_recommender.config_schema import RecommenderConfig


class Module:
    """Job mattutino: raccoglie i candidati e aggiorna le card (il briefing le legge dal DB)."""

    def run(self, ctx: RunContext) -> dict[str, Any]:
        if ctx.registry is None or ctx.plane is None:
            return {"skipped": "registry non disponibile nel contesto"}
        cfg = cast(RecommenderConfig, ctx.config) if ctx.config is not None else RecommenderConfig()
        now = utc_now()
        candidates = collect.collect_candidates(ctx.engine, ctx.registry, ctx.plane, now)
        with ctx.engine.begin() as conn:
            stored = service.store_candidates(conn, cfg, candidates, now, ctx.config_version)
        return {"candidates": len(candidates), "stored": stored}
