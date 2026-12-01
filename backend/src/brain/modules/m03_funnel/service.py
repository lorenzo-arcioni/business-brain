"""M03: tassi del funnel (Beta-Binomiale) e lead fermi. Legge le tabelle di M02 solo via SQL."""
from __future__ import annotations

from datetime import datetime
from typing import Any

from sqlalchemy import Connection, select

from brain.common.dp import get_table, latest_run_id
from brain.common.stats import beta_posterior, insufficient
from brain.common.timeutils import as_utc
from brain.common.types import Estimate
from brain.modules.m03_funnel.config_schema import FunnelConfig
from brain.modules.m03_funnel.models import dp_funnel_rates

MODULE_ID = "M03_funnel"


def load_leads(conn: Connection) -> list[dict[str, Any]]:
    return [dict(r) for r in conn.execute(select(get_table("leads"))).mappings()]


def _row(src: str, seg: str, stage: str, s: int, t: int, a0: float, b0: float, min_trials: int) -> dict[str, Any]:
    est = beta_posterior(s, t, a0, b0) if t >= min_trials else insufficient(t)
    return {"source_code": src, "segment_code": seg, "stage": stage, "successes": s, "trials": t,
            "mean": est.mean, "lo80": est.lo80, "hi80": est.hi80, "status": est.status}


def compute_rates(leads: list[dict[str, Any]], cfg: FunnelConfig, now: datetime) -> list[dict[str, Any]]:
    """Due tassi per (fonte, segmento). I lead troppo recenti e non ancora risolti non contano come prove."""
    acc: dict[tuple[str, str], list[int]] = {}
    for lead in leads:
        a = acc.setdefault((lead["source_code"], lead["segment_code"]), [0, 0, 0, 0])
        age = (now - as_utc(lead["created_at"])).days
        converted = lead["converted_at"] is not None
        lost = lead["lost_at"] is not None
        trial = lead["trial_at"] is not None or converted
        if age >= cfg.min_lead_age_days or trial or lost:
            a[1] += 1
            a[0] += int(trial)
        if trial and (age >= cfg.min_trial_age_days or converted or lost):
            a[3] += 1
            a[2] += int(converted)
    rows: list[dict[str, Any]] = []
    for (src, seg), (s1, t1, s2, t2) in sorted(acc.items()):
        rows.append(_row(src, seg, "lead_to_trial", s1, t1, cfg.prior_trial_a, cfg.prior_trial_b, cfg.min_trials))
        rows.append(_row(src, seg, "trial_to_paying", s2, t2, cfg.prior_paying_a, cfg.prior_paying_b,
                         cfg.min_trials))
    return rows


def read_rates(conn: Connection) -> dict[str, Any]:
    run = latest_run_id(conn, MODULE_ID)
    if run is None:
        return {"run_id": None, "rows": []}
    t = dp_funnel_rates
    q = select(t).where(t.c.run_id == run).order_by(t.c.source_code, t.c.segment_code, t.c.stage)
    rows = []
    for r in conn.execute(q).mappings():
        est = Estimate(mean=r["mean"], lo80=r["lo80"], hi80=r["hi80"], n=r["trials"], status=r["status"])
        rows.append({"source_code": r["source_code"], "segment_code": r["segment_code"], "stage": r["stage"],
                     "successes": r["successes"], "trials": r["trials"], "estimate": est.model_dump()})
    return {"run_id": str(run), "rows": rows}


def stale_leads(conn: Connection, cfg: FunnelConfig, now: datetime) -> list[dict[str, Any]]:
    """Lead senza prova, non persi né convertiti, senza contatto da almeno stale_days (i più vecchi prima)."""
    lt, pt = get_table("leads"), get_table("people")
    q = (select(lt.c.id, lt.c.source_code, lt.c.segment_code, lt.c.created_at, lt.c.last_contact_at,
                pt.c.pseudonym).join(pt, pt.c.id == lt.c.person_id)
         .where(lt.c.trial_at.is_(None), lt.c.converted_at.is_(None), lt.c.lost_at.is_(None)))
    out: list[dict[str, Any]] = []
    for r in conn.execute(q).mappings():
        days = (now - as_utc(r["last_contact_at"] or r["created_at"])).days
        if days >= cfg.stale_days:
            out.append({"lead_id": r["id"], "pseudonym": r["pseudonym"], "source_code": r["source_code"],
                        "segment_code": r["segment_code"], "days": days})
    out.sort(key=lambda x: -x["days"])
    return out[: cfg.stale_max_cards]
