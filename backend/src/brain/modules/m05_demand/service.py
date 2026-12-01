"""M05: previsione delle ore richieste per settimana e segmento (livello EWMA × stagionalità)."""
from __future__ import annotations

import math
from collections import defaultdict
from datetime import date, timedelta
from typing import Any

from sqlalchemy import Connection, select

from brain.common.dp import get_table, latest_run_id
from brain.common.stats import ewma_levels, log_ratio_std
from brain.common.timeutils import monday_of
from brain.core.db import academic_calendar
from brain.modules.m05_demand.config_schema import DemandConfig
from brain.modules.m05_demand.models import dp_demand_forecast

MODULE_ID = "M05_demand"
Z80 = 1.2816  # quantile 0,9 della normale


def week_multiplier(week: date, periods: list[dict[str, Any]], segment: str) -> float:
    """Media sui 7 giorni dei moltiplicatori dei periodi che li coprono (prodotto se si sovrappongono; 1,0 se nessuno)."""
    total = 0.0
    for i in range(7):
        d = week + timedelta(days=i)
        m = 1.0
        for p in periods:
            if p["starts_on"] <= d <= p["ends_on"] and p["segment_code"] in (None, segment):
                m *= float(p["demand_multiplier"])
        total += m
    return total / 7


def forecast_series(y: list[float], m: list[float], future_m: list[float], *, alpha: float, min_weeks: int,
                    min_sigma: float) -> list[tuple[float, float, float]] | None:
    """Ore osservate y e moltiplicatori m (stessa lunghezza) -> (q10, q50, q90) per ogni settimana futura."""
    if len(y) < max(min_weeks, 1) or len(y) != len(m):
        return None
    levels = ewma_levels([a / b for a, b in zip(y, m)], alpha)
    predicted = [levels[i - 1] * m[i] for i in range(1, len(y))]  # previsione a un passo
    sigma = log_ratio_std(y[1:], predicted, min_sigma)
    out = []
    for fm in future_m:
        q50 = levels[-1] * fm
        out.append((q50 * math.exp(-Z80 * sigma), q50, q50 * math.exp(Z80 * sigma)))
    return out


def compute_forecast(conn: Connection, cfg: DemandConfig, today: date) -> list[dict[str, Any]]:
    req = get_table("lesson_requests")
    periods = [dict(r) for r in conn.execute(select(academic_calendar)).mappings()]
    sums: dict[tuple[str, date], float] = defaultdict(float)
    for r in conn.execute(select(req.c.segment_code, req.c.requested_week, req.c.requested_hours)):
        sums[(r.segment_code, r.requested_week)] += float(r.requested_hours)  # qualunque esito
    this_monday = monday_of(today)
    last_full = this_monday - timedelta(days=7)  # la settimana in corso è incompleta
    horizon = [this_monday + timedelta(days=7 * i) for i in range(cfg.horizon_weeks)]
    segments = sorted({s for s, _ in sums} | set(cfg.fallback_weekly_hours))
    rows: list[dict[str, Any]] = []
    for seg in segments:
        first = min((w for s, w in sums if s == seg), default=None)
        weeks: list[date] = []
        if first is not None:
            w = first
            while w <= last_full:
                weeks.append(w)
                w += timedelta(days=7)
        res = forecast_series(
            [sums.get((seg, w), 0.0) for w in weeks], [week_multiplier(w, periods, seg) for w in weeks],
            [week_multiplier(w, periods, seg) for w in horizon],
            alpha=cfg.alpha, min_weeks=cfg.min_weeks, min_sigma=cfg.min_sigma)
        for i, wk in enumerate(horizon):
            base = {"week_start": wk, "segment_code": seg}
            if res is not None:
                rows.append({**base, "q10": res[i][0], "q50": res[i][1], "q90": res[i][2], "status": "ok"})
            elif seg in cfg.fallback_weekly_hours:
                v = float(cfg.fallback_weekly_hours[seg])
                rows.append({**base, "q10": v, "q50": v, "q90": v, "status": "fallback"})
            else:
                rows.append({**base, "q10": None, "q50": None, "q90": None, "status": "insufficient"})
    return rows


def read_forecast(conn: Connection) -> dict[str, Any]:
    run = latest_run_id(conn, MODULE_ID)
    if run is None:
        return {"run_id": None, "rows": []}
    t = dp_demand_forecast
    rows = [dict(r) for r in conn.execute(
        select(t.c.week_start, t.c.segment_code, t.c.q10, t.c.q50, t.c.q90, t.c.status)
        .where(t.c.run_id == run).order_by(t.c.segment_code, t.c.week_start)).mappings()]
    return {"run_id": str(run), "rows": rows}
