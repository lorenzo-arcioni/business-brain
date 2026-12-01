"""M09: incassi per anno solare (cassa), accantonamento, proiezione bootstrap e allerte."""
from __future__ import annotations

from collections import defaultdict
from datetime import date, datetime, timedelta
from decimal import Decimal
from typing import Any
from zoneinfo import ZoneInfo

import numpy as np
from numpy.typing import NDArray
from sqlalchemy import Connection, select

from brain.common.dp import get_table, latest_run_id
from brain.common.stats import insufficient
from brain.common.timeutils import monday_of
from brain.common.types import Estimate
from brain.core.db import get_settings
from brain.modules.m09_fiscal.config_schema import FiscalConfig
from brain.modules.m09_fiscal.models import dp_fiscal_projection

MODULE_ID = "M09_fiscal"
PARAM_LABELS = {"profitability_coefficient": "coefficiente di redditività", "tax_rate": "aliquota imposta sostitutiva",
                "contribution_rate": "aliquota contributi"}


def local_today() -> date:
    return datetime.now(ZoneInfo(get_settings().tz)).date()


def reserve_amount(revenue: float, coeff: float | None, tax: float | None, contrib: float | None) -> float | None:
    """ricavi x coefficiente x (imposta + contributi); None se manca un parametro."""
    if coeff is None or tax is None or contrib is None:
        return None
    d = Decimal(str(revenue)) * Decimal(str(coeff)) * (Decimal(str(tax)) + Decimal(str(contrib)))
    return float(d.quantize(Decimal("0.01")))


def missing_params(cfg: FiscalConfig) -> list[str]:
    return [label for key, label in PARAM_LABELS.items() if getattr(cfg, key) is None]


def collected_ytd(conn: Connection, year: int) -> float:
    """Somma degli incassi con paid_on nell'anno solare (criterio di cassa)."""
    t = get_table("payments")
    q = select(t.c.amount_eur).where(t.c.paid_on >= date(year, 1, 1), t.c.paid_on <= date(year, 12, 31))
    return float(sum((Decimal(str(r[0])) for r in conn.execute(q)), Decimal("0")))


def weekly_totals(conn: Connection, start: date, end: date) -> list[float]:
    """Totali incassati per settimana (lunedì) da `start` (lunedì) fino a `end` escluso."""
    t = get_table("payments")
    tot: dict[date, float] = defaultdict(float)
    for r in conn.execute(select(t.c.paid_on, t.c.amount_eur).where(t.c.paid_on >= start, t.c.paid_on < end)):
        tot[monday_of(r.paid_on)] += float(r.amount_eur)
    return [tot.get(start + timedelta(days=7 * i), 0.0) for i in range((end - start).days // 7)]


def simulate_additional(weekly: list[float], remaining_days: int, n: int, seed: int) -> NDArray[np.float64] | None:
    """Bootstrap: incasso aggiuntivo fino a fine anno. None se nella finestra non ci sono incassi."""
    if not any(x > 0 for x in weekly):
        return None
    full, rest = divmod(max(remaining_days, 0), 7)
    rng = np.random.default_rng(seed)
    w = np.asarray(weekly, dtype=float)
    add = np.zeros(n)
    if full:
        add += rng.choice(w, size=(n, full)).sum(axis=1)
    if rest:
        add += (rest / 7) * rng.choice(w, size=n)
    return add


def fiscal_alerts(collected: float, q90: float | None, stay: float, exit_: float,
                  levels: list[float]) -> list[dict[str, Any]]:
    out: list[dict[str, Any]] = []
    reached = [lv for lv in sorted(levels) if collected + 1e-9 >= lv * stay]
    if reached:
        out.append({"code": "level", "level": reached[-1], "blocking": reached[-1] >= 1.0})
    if collected + 1e-9 >= exit_:
        out.append({"code": "exit_reached", "blocking": True})
    if q90 is not None and q90 > stay:
        out.append({"code": "q90_over", "blocking": True})
    return out


def build_projection(conn: Connection, cfg: FiscalConfig, today: date) -> dict[str, Any]:
    year = today.year
    collected = round(collected_ytd(conn, year), 2)
    monday = monday_of(today)
    weekly = weekly_totals(conn, monday - timedelta(days=7 * cfg.window_weeks), monday)
    draws = simulate_additional(weekly, (date(year, 12, 31) - today).days, cfg.bootstrap_n, cfg.seed)
    stay, exit_ = float(cfg.stay_threshold_eur), float(cfg.exit_threshold_eur)
    p_stay: float | None = None
    p_exit: float | None = None
    if draws is None:
        proj: dict[str, Any] = {"status": "insufficient", "q10": None, "q50": None, "q90": None,
                                "estimate": insufficient(0).model_dump()}
    else:
        totals = collected + draws
        q10, q50, q90 = (round(float(x), 2) for x in np.quantile(totals, [0.1, 0.5, 0.9]))
        est = Estimate(mean=round(float(totals.mean()), 2), lo80=q10, hi80=q90,
                       n=sum(1 for x in weekly if x > 0), status="ok")
        proj = {"status": "ok", "q10": q10, "q50": q50, "q90": q90, "estimate": est.model_dump()}
        p_stay = round(float((totals > stay).mean()), 4)
        p_exit = round(float((totals > exit_).mean()), 4)
    missing = missing_params(cfg)
    return {
        "year": year, "as_of": today, "collected_eur": collected, "projected_eur": proj,
        "reserve_eur": reserve_amount(collected, cfg.profitability_coefficient, cfg.tax_rate, cfg.contribution_rate),
        "missing_params": missing, "status": "insufficient" if missing else "ok",
        "thresholds": {
            "stay": {"eur": stay, "pct_collected": round(collected / stay, 4), "p_exceed": p_stay},
            "exit": {"eur": exit_, "pct_collected": round(collected / exit_, 4), "p_exceed": p_exit},
            "alerts": fiscal_alerts(collected, proj["q90"], stay, exit_, cfg.alert_levels),
        },
    }


def read_snapshot(conn: Connection) -> dict[str, Any]:
    run = latest_run_id(conn, MODULE_ID)
    if run is None:
        return {"run_id": None, "row": None}
    t = dp_fiscal_projection
    r = conn.execute(select(t).where(t.c.run_id == run)).mappings().first()
    return {"run_id": str(run), "row": dict(r) if r else None}
