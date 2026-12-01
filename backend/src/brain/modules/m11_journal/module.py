from __future__ import annotations

from typing import Any

from brain.core.scheduler import RunContext
from brain.modules.m11_journal import service


class Module:
    def run(self, ctx: RunContext) -> dict[str, Any]:
        min_n = int(getattr(ctx.config, "min_decisions_for_brier", 1))
        with ctx.engine.connect() as conn:
            return service.calibration(conn, min_n)
