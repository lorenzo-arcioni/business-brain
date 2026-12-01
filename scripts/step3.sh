#!/usr/bin/env bash
# Passo 3: M03 Funnel (lite), M05 Domanda (lite), M08 Tempo e capacità (regole). Eseguire dalla radice del repo.
set -euo pipefail

w() { mkdir -p "$(dirname "$1")"; if [ -e "$1" ] && [ "${FORCE:-0}" != 1 ]; then echo "SKIP $1"; cat >/dev/null; else cat >"$1"; echo "OK   $1"; fi; }

B=backend/src/brain
M3=$B/modules/m03_funnel
M5=$B/modules/m05_demand
M8=$B/modules/m08_capacity

# ====================== core e common ======================
w $B/core/runs.py <<'__EOF__'
from __future__ import annotations

from typing import Any, cast

from fastapi import APIRouter, HTTPException, Request
from sqlalchemy import select

from brain.core.db import model_runs
from brain.core.registry import Registry
from brain.core.scheduler import make_runner

router = APIRouter(prefix="/api/modules", tags=["modules"])


@router.post("/{module_id}/run")
def run_module(module_id: str, request: Request) -> dict[str, Any]:
    """Esegue subito il job del modulo e riporta l'esito dell'ultimo model_run."""
    reg = cast(Registry, request.app.state.registry)
    if module_id not in reg.modules:
        raise HTTPException(404, f"Modulo sconosciuto: {module_id}")
    if not reg.status[module_id].enabled:
        raise HTTPException(503, f"Modulo {module_id} disattivato")
    engine = request.app.state.engine
    make_runner(engine, reg, request.app.state.plane)(module_id)
    with engine.connect() as c:
        r = c.execute(
            select(model_runs).where(model_runs.c.module_id == module_id)
            .order_by(model_runs.c.started_at.desc()).limit(1)
        ).mappings().first()
    if r is None:
        raise HTTPException(404, f"Il modulo {module_id} non ha un job eseguibile")
    return {
        "module_id": module_id, "run_id": str(r["id"]), "status": r["status"],
        "started_at": r["started_at"].isoformat() if r["started_at"] else None,
        "finished_at": r["finished_at"].isoformat() if r["finished_at"] else None,
        "config_version": r["config_version"], "summary": r["summary"],
    }
__EOF__

w $B/common/types.py <<'__EOF__'
from __future__ import annotations

from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field

Confidence = Literal["alta", "media", "bassa", "insufficiente"]
EvidenceType = Literal["osservazionale", "sperimentale", "regola"]


class Estimate(BaseModel):
    """Numero stimato. Se status è «insufficient» i campi numerici sono None."""

    mean: float | None = None
    lo80: float | None = None
    hi80: float | None = None
    n: int
    status: Literal["ok", "insufficient"]


class Evidence(BaseModel):
    label: str
    value: str
    estimate: Estimate | None = None


class Recommendation(BaseModel):
    module_id: str
    kind: str
    dedup_key: str
    title: str
    action: str
    rationale: list[Evidence] = Field(default_factory=list)
    expected_value: Estimate | None = None
    effort_hours: float = 0.0
    confidence: Confidence
    evidence_type: EvidenceType
    urgency_days: int | None = None
    reversible: bool = True
    blocking: bool = False
    expires_at: datetime | None = None
    config_version: int | None = None
    module_version: str | None = None
__EOF__

w $B/common/stats.py <<'__EOF__'
from __future__ import annotations

import math
from collections.abc import Sequence

from scipy.stats import beta as _beta

from brain.common.types import Estimate


def beta_posterior(successes: int, trials: int, prior_a: float, prior_b: float) -> Estimate:
    """Posteriore Beta-Binomiale: media e intervallo credibile 80% (quantili 0,1 e 0,9)."""
    if prior_a <= 0 or prior_b <= 0:
        raise ValueError("I parametri del prior devono essere positivi")
    if trials < 0 or successes < 0 or successes > trials:
        raise ValueError("Successi e prove non coerenti")
    a = prior_a + successes
    b = prior_b + trials - successes
    lo = float(_beta.ppf(0.1, a, b))
    hi = float(_beta.ppf(0.9, a, b))
    return Estimate(mean=a / (a + b), lo80=lo, hi80=hi, n=trials, status="ok")


def insufficient(n: int) -> Estimate:
    return Estimate(n=n, status="insufficient")


def ewma_levels(values: Sequence[float], alpha: float) -> list[float]:
    """Livello della media mobile esponenziale dopo ogni osservazione (il primo = prima osservazione)."""
    if not values:
        raise ValueError("Serie vuota")
    if not 0 < alpha <= 1:
        raise ValueError("alpha deve stare in (0, 1]")
    levels = [float(values[0])]
    for v in values[1:]:
        levels.append(alpha * float(v) + (1 - alpha) * levels[-1])
    return levels


def ewma(values: Sequence[float], alpha: float) -> float:
    return ewma_levels(values, alpha)[-1]


def log_ratio_std(observed: Sequence[float], predicted: Sequence[float], min_sigma: float) -> float:
    """Deviazione standard dei log(osservato/previsto) (solo coppie positive), con un minimo."""
    ratios = [math.log(o / p) for o, p in zip(observed, predicted) if o > 0 and p > 0]
    if len(ratios) < 2:
        return min_sigma
    mean = sum(ratios) / len(ratios)
    var = sum((r - mean) ** 2 for r in ratios) / (len(ratios) - 1)
    return max(math.sqrt(var), min_sigma)
__EOF__

w $B/common/dp.py <<'__EOF__'
from __future__ import annotations

import uuid

from sqlalchemy import Connection, Numeric, Table, select

from brain.core.db import metadata, model_runs

Num = Numeric(asdecimal=False)  # numeri dei prodotti-dati: float in Python


def latest_run_id(conn: Connection, module_id: str) -> uuid.UUID | None:
    """Id dell'ultima esecuzione riuscita di un modulo."""
    r = conn.execute(
        select(model_runs.c.id)
        .where(model_runs.c.module_id == module_id, model_runs.c.status == "ok")
        .order_by(model_runs.c.started_at.desc()).limit(1)
    ).first()
    return None if r is None else uuid.UUID(str(r[0]))


def get_table(name: str) -> Table:
    """Tabella registrata sul metadata (sola lettura per i moduli che non la possiedono)."""
    t = metadata.tables.get(name)
    if t is None:
        raise LookupError(f"Tabella {name} non disponibile (modulo non caricato)")
    return t
__EOF__

# ====================== M03 Funnel ======================
w $M3/__init__.py <<'__EOF__'
"""M03 Funnel (lite)."""
__EOF__

w $M3/module.yaml <<'__EOF__'
id: M03_funnel
name: Funnel
version: 0.1.0
layer: model
depends_on: [M02_crm]
optional_deps: []
consumes: []
provides: [dp.funnel_rates]
tables_owned: [dp_funnel_rates]
schedule: daily 05:30
feature_flag: modules.M03_funnel.enabled
degraded_mode: nessuna modalità degradata
recommenders: [lead_stale]
config_schema: config_schema.py
ui: {route: /lead, label: Lead e funnel, order: 30}
__EOF__

w $M3/config_schema.py <<'__EOF__'
from brain.core.config_plane import ModuleConfig, Param


class FunnelConfig(ModuleConfig):
    prior_trial_a: float = Param(2.0, min=0.1, max=1000, label="Prior contatto → prova (a)", group="Prior",
                                 help="Beta(a, b): a/(a+b) = tasso atteso. [IPOTESI]")
    prior_trial_b: float = Param(8.0, min=0.1, max=1000, label="Prior contatto → prova (b)", group="Prior")
    prior_paying_a: float = Param(5.0, min=0.1, max=1000, label="Prior prova → pagante (a)", group="Prior")
    prior_paying_b: float = Param(5.0, min=0.1, max=1000, label="Prior prova → pagante (b)", group="Prior")
    min_trials: int = Param(10, min=1, max=1000, label="Prove minime per mostrare un tasso", group="Soglie")
    min_lead_age_days: int = Param(14, min=0, max=365, unit="giorni", group="Soglie",
                                   label="Età minima di un lead per contarlo nel tasso contatto → prova")
    min_trial_age_days: int = Param(21, min=0, max=365, unit="giorni", group="Soglie",
                                    label="Età minima di un lead per contarlo nel tasso prova → pagante")
    stale_days: int = Param(5, min=1, max=90, unit="giorni", label="Giorni senza contatto per un lead fermo",
                            group="Lead fermi")
    stale_max_cards: int = Param(3, min=1, max=10, label="Massimo di card «lead fermo»", group="Lead fermi")
__EOF__

w $M3/models.py <<'__EOF__'
from __future__ import annotations

from sqlalchemy import CheckConstraint, Column, ForeignKey, Integer, Table, Text, Uuid

from brain.common.dp import Num
from brain.core.db import metadata

dp_funnel_rates = Table(
    "dp_funnel_rates", metadata,
    Column("run_id", Uuid, ForeignKey("model_runs.id"), nullable=False, index=True),
    Column("source_code", Text, nullable=False), Column("segment_code", Text, nullable=False),
    Column("stage", Text, nullable=False),
    Column("successes", Integer, nullable=False), Column("trials", Integer, nullable=False),
    Column("mean", Num), Column("lo80", Num), Column("hi80", Num),
    Column("status", Text, nullable=False),
    CheckConstraint("stage IN ('lead_to_trial','trial_to_paying')", name="ck_dp_funnel_stage"),
)
__EOF__

w $M3/service.py <<'__EOF__'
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
__EOF__

w $M3/recommenders.py <<'__EOF__'
from __future__ import annotations

from datetime import datetime

from sqlalchemy import Connection

from brain.common.types import Evidence, Recommendation
from brain.modules.m03_funnel.config_schema import FunnelConfig
from brain.modules.m03_funnel.service import MODULE_ID, stale_leads

TEMPLATE_LEAD_STALE = "Ricontatta {pseudonym}: nessun contatto da {days} giorni, lead da {source}."
ACTION_LEAD_STALE = "Scrivi o chiama oggi e registra il contatto."


def lead_stale(conn: Connection, cfg: FunnelConfig, now: datetime) -> list[Recommendation]:
    out: list[Recommendation] = []
    for s in stale_leads(conn, cfg, now):
        out.append(Recommendation(
            module_id=MODULE_ID, kind="lead_stale", dedup_key=f"lead_stale:{s['lead_id']}",
            title=TEMPLATE_LEAD_STALE.format(pseudonym=s["pseudonym"], days=s["days"], source=s["source_code"]),
            action=ACTION_LEAD_STALE,
            rationale=[Evidence(label="Giorni dall'ultimo contatto", value=str(s["days"])),
                       Evidence(label="Fonte", value=s["source_code"]),
                       Evidence(label="Segmento", value=s["segment_code"])],
            effort_hours=0.1, confidence="media", evidence_type="regola", urgency_days=1))
    return out
__EOF__

w $M3/router.py <<'__EOF__'
from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Request

from brain.common.timeutils import utc_now
from brain.modules.m03_funnel import recommenders, service

router = APIRouter(tags=["funnel"])


@router.get("/rates")
def get_rates(request: Request) -> Any:
    with request.app.state.engine.connect() as conn:
        return service.read_rates(conn)


@router.get("/stale")
def get_stale(request: Request) -> Any:
    cfg = request.app.state.plane.snapshot(service.MODULE_ID)
    with request.app.state.engine.connect() as conn:
        return [r.model_dump(mode="json") for r in recommenders.lead_stale(conn, cfg, utc_now())]
__EOF__

w $M3/module.py <<'__EOF__'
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
__EOF__

w $M3/tests/__init__.py <<'__EOF__'
"""Test di M03."""
__EOF__

w $M3/tests/test_funnel.py <<'__EOF__'
from __future__ import annotations

import uuid
from datetime import timedelta
from typing import Any

import pytest

from brain.common.timeutils import utc_now
from brain.core.db import metadata
from brain.modules.m03_funnel.config_schema import FunnelConfig
from brain.modules.m03_funnel.service import compute_rates

pytestmark = pytest.mark.filterwarnings("ignore::sqlalchemy.exc.SAWarning")
NOW = utc_now()


def L(age: int, *, trial: bool = False, converted: bool = False, lost: bool = False) -> dict[str, Any]:
    return {"source_code": "youtube", "segment_code": "univ_python", "created_at": NOW - timedelta(days=age),
            "trial_at": NOW - timedelta(days=max(age - 1, 0)) if trial else None,
            "converted_at": NOW if converted else None, "lost_at": NOW if lost else None}


def by_stage(rows: list[dict[str, Any]]) -> dict[str, dict[str, Any]]:
    return {r["stage"]: r for r in rows}


def old_batch() -> list[dict[str, Any]]:
    return [L(30, trial=i < 3, converted=i == 0) for i in range(12)]


def test_rates_and_min_trials():
    r = by_stage(compute_rates(old_batch(), FunnelConfig(), NOW))
    a = r["lead_to_trial"]
    assert (a["successes"], a["trials"], a["status"]) == (3, 12, "ok")
    assert a["mean"] == pytest.approx(5 / 22)  # Beta(2,8) + 3 su 12
    b = r["trial_to_paying"]
    assert (b["successes"], b["trials"], b["status"], b["mean"]) == (1, 3, "insufficient", None)
    few = by_stage(compute_rates(old_batch()[:9], FunnelConfig(), NOW))
    assert few["lead_to_trial"]["status"] == "insufficient"


def test_recent_leads_are_excluded_unless_resolved():
    base = by_stage(compute_rates(old_batch() + [L(2) for _ in range(5)], FunnelConfig(), NOW))
    assert base["lead_to_trial"]["trials"] == 12
    plus = by_stage(compute_rates(old_batch() + [L(2, trial=True), L(2, lost=True)], FunnelConfig(), NOW))
    assert (plus["lead_to_trial"]["trials"], plus["lead_to_trial"]["successes"]) == (14, 4)
    assert plus["trial_to_paying"]["trials"] == 3  # il lead recente con prova non è ancora «maturo»


def add_lead(db, *, age: int = 30, trial: bool = False, contact_days: int | None = None) -> None:
    pid = uuid.uuid4()
    with db.begin() as c:
        c.execute(metadata.tables["people"].insert().values(id=pid, pseudonym="P-" + pid.hex[:6].upper()))
        c.execute(metadata.tables["leads"].insert().values(
            person_id=pid, created_at=NOW - timedelta(days=age), source_code="youtube",
            segment_code="univ_python", trial_at=NOW - timedelta(days=age - 1) if trial else None,
            last_contact_at=NOW - timedelta(days=contact_days) if contact_days is not None else None))


def test_run_endpoint_and_read(db, app_client):
    for i in range(12):
        add_lead(db, trial=i < 3)
    r = app_client.post("/api/modules/M03_funnel/run")
    assert r.status_code == 200 and r.json()["status"] == "ok", r.text
    rows = app_client.get("/api/M03_funnel/rates").json()["rows"]
    first = next(x for x in rows if x["stage"] == "lead_to_trial")
    assert first["trials"] == 12 and first["estimate"]["status"] == "ok" and first["estimate"]["n"] == 12
    assert app_client.post("/api/modules/M99_nope/run").status_code == 404


def test_stale_leads_max_three(db, app_client):
    for _ in range(4):
        add_lead(db, age=20, contact_days=10)
    add_lead(db, age=20, contact_days=1)
    add_lead(db, age=20, contact_days=12, trial=True)  # ha già la prova: non è fermo
    recs = app_client.get("/api/M03_funnel/stale").json()
    assert len(recs) == 3
    assert recs[0]["title"].startswith("Ricontatta P-") and "10 giorni" in recs[0]["title"]
    assert recs[0]["kind"] == "lead_stale" and recs[0]["evidence_type"] == "regola"
__EOF__

# ====================== M05 Domanda ======================
w $M5/__init__.py <<'__EOF__'
"""M05 Domanda (lite)."""
__EOF__

w $M5/module.yaml <<'__EOF__'
id: M05_demand
name: Previsione della domanda
version: 0.1.0
layer: model
depends_on: [M02_crm]
optional_deps: []
consumes: []
provides: [dp.demand_forecast]
tables_owned: [dp_demand_forecast]
schedule: daily 05:00
feature_flag: modules.M05_demand.enabled
degraded_mode: nessuna modalità degradata
recommenders: []
config_schema: config_schema.py
ui: {route: /domanda, label: Domanda, order: 40}
__EOF__

w $M5/config_schema.py <<'__EOF__'
from brain.core.config_plane import ModuleConfig, Param


class DemandConfig(ModuleConfig):
    alpha: float = Param(0.3, min=0.01, max=1.0, label="Reattività del livello (alpha)", group="Modello",
                         help="Peso dell'ultima settimana nella media mobile esponenziale. [IPOTESI]")
    min_weeks: int = Param(6, min=2, max=52, unit="settimane", label="Settimane minime di storico", group="Soglie")
    min_sigma: float = Param(0.25, min=0.01, max=2.0, label="Incertezza minima (σ dei log-rapporti)",
                             group="Modello")
    horizon_weeks: int = Param(8, min=1, max=26, unit="settimane", label="Orizzonte di previsione",
                               group="Modello")
    fallback_weekly_hours: dict[str, float] = Param(
        {}, label="Ore settimanali stimate a mano per segmento", group="Fallback",
        help="Usate solo se lo storico non basta. Esempio: {\"univ_python\": 4}.")

    def cross_validate(self) -> None:
        if any(v < 0 for v in self.fallback_weekly_hours.values()):
            raise ValueError("fallback_weekly_hours: valori negativi non ammessi")
__EOF__

w $M5/models.py <<'__EOF__'
from __future__ import annotations

from sqlalchemy import Column, Date, ForeignKey, Table, Text, Uuid

from brain.common.dp import Num
from brain.core.db import metadata

dp_demand_forecast = Table(
    "dp_demand_forecast", metadata,
    Column("run_id", Uuid, ForeignKey("model_runs.id"), nullable=False, index=True),
    Column("week_start", Date, nullable=False), Column("segment_code", Text, nullable=False),
    Column("q10", Num), Column("q50", Num), Column("q90", Num),
    Column("status", Text, nullable=False),  # ok | insufficient | fallback
)
__EOF__

w $M5/service.py <<'__EOF__'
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
__EOF__

w $M5/router.py <<'__EOF__'
from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Request

from brain.modules.m05_demand import service

router = APIRouter(tags=["demand"])


@router.get("/forecast")
def get_forecast(request: Request) -> Any:
    with request.app.state.engine.connect() as conn:
        return service.read_forecast(conn)
__EOF__

w $M5/module.py <<'__EOF__'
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
__EOF__

w $M5/tests/__init__.py <<'__EOF__'
"""Test di M05."""
__EOF__

w $M5/tests/test_demand.py <<'__EOF__'
from __future__ import annotations

import uuid
from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo

import pytest

from brain.core.db import get_settings, metadata
from brain.modules.m05_demand.service import forecast_series, week_multiplier

pytestmark = pytest.mark.filterwarnings("ignore::sqlalchemy.exc.SAWarning")
P = "/api/M05_demand"
KW = dict(alpha=0.3, min_weeks=6, min_sigma=0.25)


def test_a9_constant_weeks_and_insufficient():
    res = forecast_series([4.0] * 6, [1.0] * 6, [1.0] * 8, **KW)
    assert res is not None and len(res) == 8
    for q10, q50, q90 in res:
        assert q50 == pytest.approx(4.0) and q10 < q50 < q90
    assert forecast_series([4.0] * 5, [1.0] * 5, [1.0] * 8, **KW) is None


def test_seasonal_multiplier():
    mon = date(2026, 12, 7)
    per = [{"starts_on": mon, "ends_on": mon + timedelta(days=2), "segment_code": None, "demand_multiplier": 2.0}]
    assert week_multiplier(mon, per, "univ_python") == pytest.approx(10 / 7)  # 3 giorni ×2 e 4 giorni ×1
    assert week_multiplier(mon + timedelta(days=7), per, "univ_python") == 1.0
    per[0]["segment_code"] = "sup_mat"
    assert week_multiplier(mon, per, "univ_python") == 1.0
    assert week_multiplier(mon, per, "sup_mat") == pytest.approx(10 / 7)


def test_seasonality_scales_forecast():
    res = forecast_series([4.0] * 6, [1.0] * 6, [1.0, 2.0], **KW)
    assert res is not None and res[1][1] == pytest.approx(2 * res[0][1])


def monday_now() -> date:
    d = datetime.now(ZoneInfo(get_settings().tz)).date()
    return d - timedelta(days=d.weekday())


def seed_requests(db, n_weeks: int, hours: float = 4.0) -> None:
    pid = uuid.uuid4()
    with db.begin() as c:
        c.execute(metadata.tables["people"].insert().values(id=pid, pseudonym="P-" + pid.hex[:6].upper()))
        for k in range(1, n_weeks + 1):
            declined = k % 2 == 0  # contano tutti gli esiti
            c.execute(metadata.tables["lesson_requests"].insert().values(
                person_id=pid, segment_code="univ_python", requested_hours=hours,
                requested_week=monday_now() - timedelta(days=7 * k),
                outcome="declined" if declined else "accepted",
                decline_reason_code="capacita" if declined else None))


def test_run_six_weeks_gives_forecast(db, app_client):
    seed_requests(db, 6)
    assert app_client.post("/api/modules/M05_demand/run").json()["status"] == "ok"
    rows = app_client.get(f"{P}/forecast").json()["rows"]
    assert len(rows) == 8 and all(r["status"] == "ok" for r in rows)
    assert all(r["q50"] == pytest.approx(4.0) for r in rows)
    assert rows[0]["week_start"] == monday_now().isoformat()


def test_run_five_weeks_is_insufficient(db, app_client):
    seed_requests(db, 5)
    app_client.post("/api/modules/M05_demand/run")
    rows = app_client.get(f"{P}/forecast").json()["rows"]
    assert len(rows) == 8 and all(r["status"] == "insufficient" and r["q50"] is None for r in rows)


def test_fallback_weekly_hours(db, app_client):
    seed_requests(db, 3)
    r = app_client.put("/api/config/M05_demand.fallback_weekly_hours", json={"value": {"univ_python": 3.0}})
    assert r.status_code == 200, r.text
    app_client.post("/api/modules/M05_demand/run")
    rows = app_client.get(f"{P}/forecast").json()["rows"]
    assert all(r["status"] == "fallback" and r["q50"] == 3.0 for r in rows)
__EOF__

# ====================== M08 Tempo e capacità ======================
w $M8/__init__.py <<'__EOF__'
"""M08 Tempo e capacità (regole)."""
__EOF__

w $M8/module.yaml <<'__EOF__'
id: M08_capacity
name: Tempo e capacità
version: 0.1.0
layer: decision
depends_on: [M02_crm]
optional_deps: [M05_demand]
consumes: []
provides: [dp.capacity_plan]
tables_owned: [time_logs, day_logs, dp_capacity_plan]
schedule: daily 04:00
feature_flag: modules.M08_capacity.enabled
degraded_mode: senza M05 il confronto domanda/capacità non viene calcolato
recommenders: [capacity_pressure, overload]
config_schema: config_schema.py
ui: {route: /oggi, label: Oggi, order: 10}
__EOF__

w $M8/config_schema.py <<'__EOF__'
from brain.core.config_plane import ModuleConfig, Param


class CapacityConfig(ModuleConfig):
    h_max_by_weekday: list[float] = Param([8.0, 8.0, 8.0, 8.0, 8.0, 6.0, 0.0], min=0, max=14, unit="h",
        label="Ore massime per giorno (lun-dom)", group="Vincoli", widget="weekdays",
        help="Limite duro. 0 = giorno di riposo.")
    h_soft_by_weekday: list[float] = Param([6.0, 6.0, 6.0, 6.0, 6.0, 4.0, 0.0], min=0, max=14, unit="h",
        label="Ore consigliate per giorno (lun-dom)", group="Vincoli", widget="weekdays")
    prep_ratio: float = Param(0.5, min=0, max=3, unit="h per h", label="Preparazione per ora di lezione",
                              group="Lezioni")  # [IPOTESI]
    admin_hours_per_lesson_day: float = Param(0.25, min=0, max=2, unit="h", group="Lezioni",
                                              label="Amministrazione nei giorni con lezioni")
    videos_per_month: int = Param(4, min=0, max=30, label="Video al mese", group="Contenuti")
    hours_per_video: float = Param(6.0, min=0.5, max=40, unit="h", label="Ore medie per video",
                                   group="Contenuti")  # [IPOTESI]
    content_share: float = Param(0.3, min=0, max=0.8, label="Quota di ore di lavoro per i contenuti",
                                 group="Contenuti")  # [IPOTESI]
    content_categories: list[str] = Param(
        ["content_script", "content_record", "content_edit", "content_promo"],
        label="Categorie di tempo che contano come contenuti", group="Contenuti")
    non_work_categories: list[str] = Param(
        ["rest", "study_own"], label="Categorie escluse dalle ore di lavoro (guardrail)", group="Benessere")
    wellbeing_weeks: int = Param(3, min=1, max=8, unit="settimane", group="Benessere",
                                 label="Settimane consecutive sopra le ore consigliate prima dell'allerta")
    free_capacity_ratio: float = Param(0.6, min=0.1, max=1.0, group="Domanda e capacità",
                                       label="Domanda (q90) sotto questa quota della capacità = capacità libera")

    def cross_validate(self) -> None:
        if len(self.h_max_by_weekday) != 7 or len(self.h_soft_by_weekday) != 7:
            raise ValueError("Servono 7 valori (lun-dom)")
        if any(s > m for s, m in zip(self.h_soft_by_weekday, self.h_max_by_weekday)):
            raise ValueError("Le ore consigliate non possono superare le ore massime")
__EOF__

w $M8/models.py <<'__EOF__'
from __future__ import annotations

import uuid

from sqlalchemy import (
    CheckConstraint, Column, Date, ForeignKey, Numeric, SmallInteger, Table, Text, UniqueConstraint, Uuid,
)

from brain.common.dp import Num
from brain.core.db import metadata

day_logs = Table(
    "day_logs", metadata,
    Column("log_on", Date, primary_key=True), Column("energy", SmallInteger), Column("note", Text),
    CheckConstraint("energy BETWEEN 1 AND 5", name="ck_day_logs_energy"),
)

time_logs = Table(
    "time_logs", metadata,
    Column("id", Uuid, primary_key=True, default=uuid.uuid4),
    Column("log_on", Date, nullable=False), Column("category_code", Text, nullable=False),
    Column("hours", Numeric(4, 2, asdecimal=False), nullable=False),
    Column("source", Text, nullable=False, default="manual"),
    UniqueConstraint("log_on", "category_code", "source", name="uq_time_logs_day_cat_src"),
    CheckConstraint("hours >= 0 AND hours <= 24", name="ck_time_logs_hours"),
    CheckConstraint("source IN ('manual','calendar')", name="ck_time_logs_source"),
)

dp_capacity_plan = Table(
    "dp_capacity_plan", metadata,
    Column("run_id", Uuid, ForeignKey("model_runs.id"), nullable=False, index=True),
    Column("plan_on", Date, nullable=False), Column("category_code", Text, nullable=False),
    Column("hours", Num), Column("note", Text),
)
__EOF__

w $M8/plan.py <<'__EOF__'
"""M08: regole di 17.6 come funzioni pure (nessun accesso al DB)."""
from __future__ import annotations

from collections.abc import Mapping
from dataclasses import dataclass, field
from datetime import date, timedelta

WEEKS_PER_MONTH = 4.345
EPS = 1e-9


@dataclass
class DayPlan:
    h_target: float
    lesson_h: float
    prep_h: float
    admin_h: float
    content_h: float
    alerts: list[str] = field(default_factory=list)

    @property
    def fixed_h(self) -> float:
        return self.lesson_h + self.prep_h + self.admin_h

    @property
    def total_h(self) -> float:
        return self.fixed_h + self.content_h


def content_week_target(videos_per_month: float, hours_per_video: float, content_share: float,
                        working_h_sum: float) -> float:
    return max(videos_per_month * hours_per_video / WEEKS_PER_MONTH, content_share * working_h_sum)


def compute_day(*, h_soft: float, h_max: float, lesson_h: float, prep_ratio: float, admin_per_day: float,
                content_week: float, content_done: float, working_days_left: int,
                wellbeing_trip: bool) -> DayPlan:
    alerts: list[str] = []
    target = min(h_soft, h_max) if h_max > 0 else 0.0
    prep = prep_ratio * lesson_h
    admin = admin_per_day if lesson_h > 0 else 0.0
    fixed = lesson_h + prep + admin
    if h_max <= 0 and lesson_h > 0:
        alerts.append("rest_day_lessons")
    if fixed > h_max + EPS:
        alerts.append("overload")
    residual = target - fixed
    content = 0.0
    if wellbeing_trip:
        alerts.append("wellbeing")
    elif h_max > 0 and residual > 0:
        wanted = (content_week - content_done) / max(working_days_left, 1)
        content = min(max(wanted, 0.0), residual)
    return DayPlan(target, lesson_h, prep, admin, content, alerts)


def wellbeing_tripped(daily: Mapping[date, float], today: date, soft_avg: float, weeks: int) -> bool:
    """Vero se la media giornaliera dei 7 giorni supera soft_avg in ognuna delle ultime `weeks` settimane."""
    for k in range(weeks):
        end = today - timedelta(days=7 * k)
        if sum(daily.get(end - timedelta(days=i), 0.0) for i in range(7)) / 7 <= soft_avg:
            return False
    return True


def weekly_capacity(h_soft: list[float], content_week: float, admin_per_day: float, working_days: int,
                    prep_ratio: float) -> float:
    return max((sum(h_soft) - content_week - admin_per_day * working_days) / (1 + prep_ratio), 0.0)


def pressure(d_q10: float, d_q90: float, capacity: float, free_ratio: float) -> str | None:
    if d_q10 > capacity:
        return "saturated"
    if d_q90 < free_ratio * capacity:
        return "free"
    return None
__EOF__

w $M8/service.py <<'__EOF__'
"""M08: accesso ai dati e piano del giorno. Legge M02 e M05 solo via SQL sul metadata."""
from __future__ import annotations

import re
from collections import defaultdict
from datetime import date, datetime, time, timedelta, timezone
from typing import Any
from zoneinfo import ZoneInfo

from sqlalchemy import Connection, func, insert, select, update

from brain.common.dp import get_table, latest_run_id
from brain.common.timeutils import as_utc
from brain.core.db import metadata, module_state, taxonomies
from brain.modules.m08_capacity import plan as pl
from brain.modules.m08_capacity.config_schema import CapacityConfig
from brain.modules.m08_capacity.models import day_logs, time_logs

CODE_RE = re.compile(r"^[a-z0-9_]{1,40}$")


class InvalidInput(ValueError):
    pass


# ---- registrazione ----
def _check_category(conn: Connection, code: str, log_on: date) -> None:
    rows = conn.execute(select(taxonomies.c.code, taxonomies.c.archived)
                        .where(taxonomies.c.kind == "time_category")).all()
    if not rows:  # tassonomie non ancora seminate: si accettano codici ben formati
        if not CODE_RE.match(code):
            raise InvalidInput(f"Codice di categoria non valido: {code}")
        return
    found = {r.code: r.archived for r in rows}
    if code not in found:
        raise InvalidInput(f"Categoria di tempo sconosciuta: {code}")
    if found[code]:
        has = conn.execute(select(time_logs.c.id).where(time_logs.c.log_on == log_on,
                                                        time_logs.c.category_code == code)).first()
        if has is None:
            raise InvalidInput(f"Categoria archiviata: {code}")


def save_quick(conn: Connection, log_on: date, hours: dict[str, float], energy: int | None,
               note: str | None) -> None:
    for code, h in hours.items():
        if not 0 <= h <= 24:
            raise InvalidInput(f"Ore fuori dai limiti (0-24) per {code}")
        _check_category(conn, code, log_on)
    for code, h in hours.items():
        cond = (time_logs.c.log_on == log_on, time_logs.c.category_code == code, time_logs.c.source == "manual")
        if conn.execute(select(time_logs.c.id).where(*cond)).first():
            conn.execute(update(time_logs).where(*cond).values(hours=round(h, 2)))
        else:
            conn.execute(insert(time_logs).values(log_on=log_on, category_code=code, hours=round(h, 2),
                                                  source="manual"))
    if energy is not None or note is not None:
        exists = conn.execute(select(day_logs.c.log_on).where(day_logs.c.log_on == log_on)).first()
        vals = {k: v for k, v in (("energy", energy), ("note", note)) if v is not None}
        if exists:
            conn.execute(update(day_logs).where(day_logs.c.log_on == log_on).values(**vals))
        else:
            conn.execute(insert(day_logs).values(log_on=log_on, **vals))


def list_logs(conn: Connection, date_from: date, date_to: date) -> list[dict[str, Any]]:
    days: dict[date, dict[str, Any]] = {}
    q = select(time_logs).where(time_logs.c.log_on >= date_from, time_logs.c.log_on <= date_to)
    for r in conn.execute(q).mappings():
        d = days.setdefault(r["log_on"], {"date": r["log_on"], "hours": defaultdict(float), "energy": None})
        d["hours"][r["category_code"]] += float(r["hours"])
    for r in conn.execute(select(day_logs).where(day_logs.c.log_on >= date_from, day_logs.c.log_on <= date_to)
                          ).mappings():
        days.setdefault(r["log_on"], {"date": r["log_on"], "hours": {}, "energy": None})["energy"] = r["energy"]
    return [{**d, "hours": dict(d["hours"])} for _, d in sorted(days.items())]


# ---- letture per il piano ----
def lesson_hours_by_day(conn: Connection, monday: date, tz: ZoneInfo) -> dict[date, float]:
    t = get_table("lessons")
    start = datetime.combine(monday, time.min, tzinfo=tz).astimezone(timezone.utc)
    end = datetime.combine(monday + timedelta(days=7), time.min, tzinfo=tz).astimezone(timezone.utc)
    out: dict[date, float] = defaultdict(float)
    q = select(t.c.starts_at, t.c.duration_min).where(
        t.c.status.in_(("scheduled", "done")), t.c.starts_at >= start, t.c.starts_at < end)
    for r in conn.execute(q):
        out[as_utc(r.starts_at).astimezone(tz).date()] += r.duration_min / 60  # una volta per lezione
    return dict(out)


def content_hours_done(conn: Connection, cfg: CapacityConfig, monday: date, today: date) -> float:
    q = select(func.coalesce(func.sum(time_logs.c.hours), 0.0)).where(
        time_logs.c.log_on >= monday, time_logs.c.log_on < today,
        time_logs.c.category_code.in_(cfg.content_categories))
    return float(conn.execute(q).scalar() or 0.0)


def work_hours_daily(conn: Connection, cfg: CapacityConfig, today: date) -> dict[date, float]:
    start = today - timedelta(days=7 * cfg.wellbeing_weeks - 1)
    out: dict[date, float] = defaultdict(float)
    q = select(time_logs.c.log_on, time_logs.c.hours).where(
        time_logs.c.log_on >= start, time_logs.c.log_on <= today,
        time_logs.c.category_code.not_in(cfg.non_work_categories))
    for r in conn.execute(q):
        out[r.log_on] += float(r.hours)
    return dict(out)


def demand_for_week(conn: Connection, monday: date) -> dict[str, Any] | None:
    """Domanda prevista (somma dei segmenti) dall'ultimo run di M05; None se M05 manca o non ha stime."""
    ms = conn.execute(select(module_state.c.enabled).where(module_state.c.module_id == "M05_demand")).first()
    t = metadata.tables.get("dp_demand_forecast")
    if (ms is not None and not ms[0]) or t is None:
        return None
    run = latest_run_id(conn, "M05_demand")
    if run is None:
        return None
    rows = conn.execute(select(t).where(t.c.run_id == run, t.c.week_start == monday,
                                        t.c.status.in_(("ok", "fallback")))).mappings().all()
    if not rows:
        return None
    return {"q10": sum(float(r["q10"]) for r in rows), "q50": sum(float(r["q50"]) for r in rows),
            "q90": sum(float(r["q90"]) for r in rows), "fallback": any(r["status"] == "fallback" for r in rows)}


# ---- piano ----
def build_plan(conn: Connection, cfg: CapacityConfig, today: date, tz: ZoneInfo) -> dict[str, Any]:
    wd = today.weekday()
    monday = today - timedelta(days=wd)
    h_soft, h_max = cfg.h_soft_by_weekday, cfg.h_max_by_weekday
    lessons = lesson_hours_by_day(conn, monday, tz)
    working = [i for i in range(7) if h_max[i] > 0]
    c_week = pl.content_week_target(cfg.videos_per_month, cfg.hours_per_video, cfg.content_share,
                                    sum(min(h_soft[i], h_max[i]) for i in working))
    done = content_hours_done(conn, cfg, monday, today)
    trip = pl.wellbeing_tripped(work_hours_daily(conn, cfg, today), today, sum(h_soft) / 7, cfg.wellbeing_weeks)
    day = pl.compute_day(
        h_soft=h_soft[wd], h_max=h_max[wd], lesson_h=lessons.get(today, 0.0), prep_ratio=cfg.prep_ratio,
        admin_per_day=cfg.admin_hours_per_lesson_day, content_week=c_week, content_done=done,
        working_days_left=sum(1 for i in working if i >= wd), wellbeing_trip=trip)
    capacity = pl.weekly_capacity(h_soft, c_week, cfg.admin_hours_per_lesson_day, len(working), cfg.prep_ratio)
    demand = demand_for_week(conn, monday)
    press = pl.pressure(demand["q10"], demand["q90"], capacity, cfg.free_capacity_ratio) if demand else None
    r2 = lambda x: round(x, 2)  # noqa: E731
    return {
        "plan_on": today, "weekday": wd, "h_soft": h_soft[wd], "h_max": h_max[wd],
        "hours": {"lesson_teach": r2(day.lesson_h), "lesson_prep": r2(day.prep_h), "admin_comms": r2(day.admin_h),
                  "content": r2(day.content_h)},
        "fixed_h": r2(day.fixed_h), "total_h": r2(day.total_h), "alerts": day.alerts,
        "week": {
            "monday": monday, "content_target": r2(c_week), "content_done": r2(done),
            "capacity_hours": r2(capacity), "pressure": press,
            "demand": {k: (r2(v) if isinstance(v, float) else v) for k, v in demand.items()} if demand else None,
            "days": [{"date": monday + timedelta(days=i), "h_soft": h_soft[i], "h_max": h_max[i],
                      "lesson_h": r2(lessons.get(monday + timedelta(days=i), 0.0))} for i in range(7)],
        },
    }
__EOF__

w $M8/schemas.py <<'__EOF__'
from __future__ import annotations

from datetime import date

from pydantic import BaseModel, Field


class QuickIn(BaseModel):
    log_on: date | None = None
    hours: dict[str, float] = {}
    energy: int | None = Field(default=None, ge=1, le=5)
    note: str | None = None
__EOF__

w $M8/recommenders.py <<'__EOF__'
from __future__ import annotations

from typing import Any

from brain.common.types import Evidence, Recommendation
from brain.modules.m08_capacity.config_schema import CapacityConfig

MODULE_ID = "M08_capacity"
TEMPLATE_SATURATED = "Domanda oltre la capacità: prevista {d} h contro {c} h disponibili."
ACTION_SATURATED = "Valuta di alzare il prezzo o di selezionare le richieste."
TEMPLATE_FREE = "Capacità libera: domanda prevista {d} h contro {c} h disponibili."
ACTION_FREE = "Dedica più ore a contenuti e promozione."
TEMPLATE_OVERLOAD = "Sovraccarico oggi: lezioni, preparazione e amministrazione richiedono {f} h, il limite è {m} h."
ACTION_OVERLOAD = "Sposta o riduci una lezione, oppure riduci la preparazione."
TEMPLATE_REST = "Lezioni fissate in un giorno di riposo ({f} h)."
TEMPLATE_WELLBEING = "Da {w} settimane lavori più delle ore consigliate: i contenuti di oggi sono sospesi."
ACTION_WELLBEING = "Programma più riposo questa settimana."


def _f(x: float) -> str:
    return f"{x:.1f}".replace(".", ",")


def recommendations(plan: dict[str, Any], cfg: CapacityConfig) -> list[Recommendation]:
    out: list[Recommendation] = []
    wk, today = plan["week"], plan["plan_on"]
    if wk["pressure"] and wk["demand"]:
        d, c, sat = wk["demand"], wk["capacity_hours"], wk["pressure"] == "saturated"
        out.append(Recommendation(
            module_id=MODULE_ID, kind="capacity_pressure", dedup_key=f"capacity_pressure:{wk['pressure']}:{wk['monday']}",
            title=(TEMPLATE_SATURATED if sat else TEMPLATE_FREE).format(d=_f(d["q50"]), c=_f(c)),
            action=ACTION_SATURATED if sat else ACTION_FREE,
            rationale=[Evidence(label="Domanda prevista (q10-q50-q90, h)",
                                value=f"{_f(d['q10'])} - {_f(d['q50'])} - {_f(d['q90'])}"
                                      + (" (stima manuale)" if d["fallback"] else "")),
                       Evidence(label="Capacità di lezione settimanale (h)", value=_f(c))],
            effort_hours=0.5, confidence="bassa" if d["fallback"] else "media", evidence_type="regola",
            urgency_days=7, reversible=True))
    alerts = plan["alerts"]
    if "overload" in alerts:
        title = (TEMPLATE_REST.format(f=_f(plan["fixed_h"])) if "rest_day_lessons" in alerts
                 else TEMPLATE_OVERLOAD.format(f=_f(plan["fixed_h"]), m=_f(plan["h_max"])))
        out.append(Recommendation(
            module_id=MODULE_ID, kind="overload", dedup_key=f"overload:day:{today}", title=title,
            action=ACTION_OVERLOAD,
            rationale=[Evidence(label="Ore fisse oggi", value=_f(plan["fixed_h"])),
                       Evidence(label="Limite massimo", value=_f(plan["h_max"]))],
            effort_hours=0.25, confidence="alta", evidence_type="regola", urgency_days=0))
    if "wellbeing" in alerts:
        out.append(Recommendation(
            module_id=MODULE_ID, kind="overload", dedup_key=f"overload:wellbeing:{wk['monday']}",
            title=TEMPLATE_WELLBEING.format(w=cfg.wellbeing_weeks), action=ACTION_WELLBEING,
            rationale=[Evidence(label="Settimane consecutive sopra le ore consigliate",
                                value=str(cfg.wellbeing_weeks))],
            effort_hours=0.0, confidence="alta", evidence_type="regola", urgency_days=0))
    return out
__EOF__

w $M8/router.py <<'__EOF__'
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
__EOF__

w $M8/module.py <<'__EOF__'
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
__EOF__

w $M8/tests/__init__.py <<'__EOF__'
"""Test di M08."""
__EOF__

w $M8/tests/test_capacity.py <<'__EOF__'
from __future__ import annotations

from datetime import date, datetime, timedelta, timezone

import pytest

from brain.core.db import metadata
from brain.modules.m08_capacity.plan import compute_day, wellbeing_tripped

pytestmark = pytest.mark.filterwarnings("ignore::sqlalchemy.exc.SAWarning")
P = "/api/M08_capacity"
BASE = dict(prep_ratio=0.5, admin_per_day=0.25, content_week=4.0, content_done=0.0, working_days_left=5,
            wellbeing_trip=False)


def test_a8_today_plan():
    p = compute_day(h_soft=6, h_max=8, lesson_h=3, **BASE)
    assert p.prep_h == pytest.approx(1.5) and p.content_h == pytest.approx(0.8)
    assert p.total_h == pytest.approx(5.55) and p.alerts == []


def test_rest_day_and_rest_day_lessons():
    p = compute_day(h_soft=0, h_max=0, lesson_h=0, **BASE)
    assert p.total_h == 0 and p.alerts == []
    q = compute_day(h_soft=0, h_max=0, lesson_h=2, **BASE)
    assert "rest_day_lessons" in q.alerts and q.content_h == 0 and q.lesson_h == 2


def test_overload_blocks_content():
    p = compute_day(h_soft=6, h_max=8, lesson_h=7, **BASE)
    assert "overload" in p.alerts and p.content_h == 0 and p.fixed_h == pytest.approx(10.5)


def test_wellbeing_guardrail():
    today = date(2026, 12, 7)
    high = {today - timedelta(days=i): 8.0 for i in range(21)}
    assert wellbeing_tripped(high, today, 5.0, 3)
    low_week = {**high, **{today - timedelta(days=i): 1.0 for i in range(7, 14)}}
    assert not wellbeing_tripped(low_week, today, 5.0, 3)
    p = compute_day(h_soft=6, h_max=8, lesson_h=1, **{**BASE, "wellbeing_trip": True})
    assert p.content_h == 0 and "wellbeing" in p.alerts


def test_time_logs_upsert_and_validation(app_client):
    app_client.get("/api/M02_crm/taxonomies")  # semina le categorie di tempo
    body = {"log_on": "2026-12-07", "hours": {"content_edit": 1.0}, "energy": 3}
    assert app_client.post(f"{P}/time-logs/quick", json=body).status_code == 200
    r = app_client.post(f"{P}/time-logs/quick", json={**body, "hours": {"content_edit": 2.5}, "energy": None})
    assert r.status_code == 200
    logs = app_client.get(f"{P}/time-logs", params={"from": "2026-12-07", "to": "2026-12-07"}).json()
    assert logs == [{"date": "2026-12-07", "hours": {"content_edit": 2.5}, "energy": 3}]
    assert app_client.post(f"{P}/time-logs/quick", json={"hours": {"content_edit": 25}}).status_code == 422
    assert app_client.post(f"{P}/time-logs/quick", json={"hours": {"inventata": 1}}).status_code == 422
    assert app_client.post(f"{P}/time-logs/quick", json={"hours": {"rest": 1}, "energy": 9}).status_code == 422


def add_lesson(db, starts: datetime, minutes: int) -> None:
    with db.begin() as c:
        c.execute(metadata.tables["lessons"].insert().values(
            starts_at=starts, duration_min=minutes, segment_code="univ_python", format_code="individuale"))


def set_cfg(client, key: str, value) -> None:
    r = client.put(f"/api/config/M08_capacity.{key}", json={"value": value})
    assert r.status_code == 200, r.text


def test_a8_through_api(db, app_client):
    set_cfg(app_client, "h_soft_by_weekday", [6, 6, 6, 6, 6, 0, 0])
    set_cfg(app_client, "h_max_by_weekday", [8, 8, 8, 8, 8, 0, 0])
    set_cfg(app_client, "content_share", 0)
    set_cfg(app_client, "hours_per_video", 4.345)  # 4 video/mese × 4,345 h / 4,345 = 4 h a settimana
    add_lesson(db, datetime(2026, 12, 7, 9, 0, tzinfo=timezone.utc), 180)  # lunedì, 10:00 a Roma
    plan = app_client.get(f"{P}/plan", params={"on": "2026-12-07"}).json()
    assert plan["hours"]["lesson_teach"] == 3.0 and plan["hours"]["lesson_prep"] == 1.5
    assert plan["hours"]["content"] == pytest.approx(0.8) and plan["total_h"] == pytest.approx(5.55)
    assert plan["week"]["content_target"] == pytest.approx(4.0)


def test_rest_day_through_api(db, app_client):
    quiet = app_client.get(f"{P}/plan", params={"on": "2026-12-13"}).json()  # domenica
    assert quiet["total_h"] == 0 and quiet["alerts"] == []
    add_lesson(db, datetime(2026, 12, 13, 9, 0, tzinfo=timezone.utc), 60)
    busy = app_client.get(f"{P}/plan", params={"on": "2026-12-13"}).json()
    assert "rest_day_lessons" in busy["alerts"] and busy["hours"]["content"] == 0


def test_run_writes_snapshot(app_client):
    r = app_client.post("/api/modules/M08_capacity/run")
    assert r.status_code == 200 and r.json()["status"] == "ok", r.text
__EOF__

# ====================== migrazioni ======================
w backend/migrations/versions/m03_0001.py <<'__EOF__'
"""m03 funnel: dp_funnel_rates

Revision ID: m03_0001
Revises: m02_0001
"""
import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql as pg

revision = "m03_0001"
down_revision = "m02_0001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "dp_funnel_rates",
        sa.Column("run_id", pg.UUID(as_uuid=True), sa.ForeignKey("model_runs.id"), nullable=False),
        sa.Column("source_code", sa.Text, nullable=False), sa.Column("segment_code", sa.Text, nullable=False),
        sa.Column("stage", sa.Text, nullable=False),
        sa.Column("successes", sa.Integer, nullable=False), sa.Column("trials", sa.Integer, nullable=False),
        sa.Column("mean", sa.Numeric), sa.Column("lo80", sa.Numeric), sa.Column("hi80", sa.Numeric),
        sa.Column("status", sa.Text, nullable=False),
        sa.CheckConstraint("stage IN ('lead_to_trial','trial_to_paying')", name="ck_dp_funnel_stage"),
    )
    op.create_index("ix_dp_funnel_rates_run_id", "dp_funnel_rates", ["run_id"])
    op.execute(
        "CREATE VIEW dp_funnel_rates_latest AS SELECT * FROM dp_funnel_rates WHERE run_id = "
        "(SELECT id FROM model_runs WHERE module_id = 'M03_funnel' AND status = 'ok' "
        "ORDER BY started_at DESC LIMIT 1)")


def downgrade() -> None:
    op.execute("DROP VIEW IF EXISTS dp_funnel_rates_latest")
    op.drop_table("dp_funnel_rates")
__EOF__

w backend/migrations/versions/m05_0001.py <<'__EOF__'
"""m05 domanda: dp_demand_forecast

Revision ID: m05_0001
Revises: m03_0001
"""
import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql as pg

revision = "m05_0001"
down_revision = "m03_0001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "dp_demand_forecast",
        sa.Column("run_id", pg.UUID(as_uuid=True), sa.ForeignKey("model_runs.id"), nullable=False),
        sa.Column("week_start", sa.Date, nullable=False), sa.Column("segment_code", sa.Text, nullable=False),
        sa.Column("q10", sa.Numeric), sa.Column("q50", sa.Numeric), sa.Column("q90", sa.Numeric),
        sa.Column("status", sa.Text, nullable=False),
        sa.CheckConstraint("extract(isodow from week_start) = 1", name="ck_dp_demand_monday"),
    )
    op.create_index("ix_dp_demand_forecast_run_id", "dp_demand_forecast", ["run_id"])
    op.execute(
        "CREATE VIEW dp_demand_forecast_latest AS SELECT * FROM dp_demand_forecast WHERE run_id = "
        "(SELECT id FROM model_runs WHERE module_id = 'M05_demand' AND status = 'ok' "
        "ORDER BY started_at DESC LIMIT 1)")


def downgrade() -> None:
    op.execute("DROP VIEW IF EXISTS dp_demand_forecast_latest")
    op.drop_table("dp_demand_forecast")
__EOF__

w backend/migrations/versions/m08_0001.py <<'__EOF__'
"""m08 tempo e capacità: day_logs, time_logs, dp_capacity_plan

Revision ID: m08_0001
Revises: m05_0001
"""
import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql as pg

revision = "m08_0001"
down_revision = "m05_0001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "day_logs",
        sa.Column("log_on", sa.Date, primary_key=True), sa.Column("energy", sa.SmallInteger),
        sa.Column("note", sa.Text),
        sa.CheckConstraint("energy BETWEEN 1 AND 5", name="ck_day_logs_energy"),
    )
    op.create_table(
        "time_logs",
        sa.Column("id", pg.UUID(as_uuid=True), primary_key=True, server_default=sa.text("gen_random_uuid()")),
        sa.Column("log_on", sa.Date, nullable=False), sa.Column("category_code", sa.Text, nullable=False),
        sa.Column("hours", sa.Numeric(4, 2), nullable=False),
        sa.Column("source", sa.Text, nullable=False, server_default=sa.text("'manual'")),
        sa.UniqueConstraint("log_on", "category_code", "source", name="uq_time_logs_day_cat_src"),
        sa.CheckConstraint("hours >= 0 AND hours <= 24", name="ck_time_logs_hours"),
        sa.CheckConstraint("source IN ('manual','calendar')", name="ck_time_logs_source"),
    )
    op.create_index("ix_time_logs_log_on", "time_logs", ["log_on"])
    op.create_table(
        "dp_capacity_plan",
        sa.Column("run_id", pg.UUID(as_uuid=True), sa.ForeignKey("model_runs.id"), nullable=False),
        sa.Column("plan_on", sa.Date, nullable=False), sa.Column("category_code", sa.Text, nullable=False),
        sa.Column("hours", sa.Numeric), sa.Column("note", sa.Text),
    )
    op.create_index("ix_dp_capacity_plan_run_id", "dp_capacity_plan", ["run_id"])
    op.execute(
        "CREATE VIEW dp_capacity_plan_latest AS SELECT * FROM dp_capacity_plan WHERE run_id = "
        "(SELECT id FROM model_runs WHERE module_id = 'M08_capacity' AND status = 'ok' "
        "ORDER BY started_at DESC LIMIT 1)")


def downgrade() -> None:
    op.execute("DROP VIEW IF EXISTS dp_capacity_plan_latest")
    for t in ("dp_capacity_plan", "time_logs", "day_logs"):
        op.drop_table(t)
__EOF__

# ====================== test trasversali ======================
w $B/modules/conftest.py <<'__EOF__'
"""Fixture condivise dai test dei moduli: DB SQLite con le tabelle di tutti i moduli e app reale."""
from __future__ import annotations

import importlib
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.pool import StaticPool

import brain.modules
from brain.core.db import metadata
from brain.main import create_app

MODULES_DIR = Path(brain.modules.__file__).parent


@pytest.fixture
def db():
    for p in sorted(MODULES_DIR.glob("*/models.py")):
        importlib.import_module(f"brain.modules.{p.parent.name}.models")
    e = create_engine("sqlite://", poolclass=StaticPool, connect_args={"check_same_thread": False})
    metadata.create_all(e)
    yield e
    e.dispose()


@pytest.fixture
def app_client(db):
    app = create_app(engine=db, modules_dir=MODULES_DIR, package="brain.modules", start_scheduler=False)
    return TestClient(app)
__EOF__

w backend/tests/test_stats.py <<'__EOF__'
import pytest
from scipy.stats import beta

from brain.common.stats import beta_posterior, ewma, ewma_levels, insufficient, log_ratio_std


def test_a5_beta_binomial():
    e = beta_posterior(3, 10, 2, 8)
    assert e.status == "ok" and e.n == 10 and e.mean == pytest.approx(0.25)
    assert e.lo80 == pytest.approx(beta.ppf(0.1, 5, 15)) and e.hi80 == pytest.approx(beta.ppf(0.9, 5, 15))


def test_interval_shrinks_with_n():
    small, big = beta_posterior(3, 10, 2, 8), beta_posterior(30, 100, 2, 8)
    assert (big.hi80 - big.lo80) < (small.hi80 - small.lo80)


def test_invalid_inputs_and_insufficient():
    with pytest.raises(ValueError):
        beta_posterior(5, 3, 2, 8)
    with pytest.raises(ValueError):
        beta_posterior(1, 3, 0, 8)
    e = insufficient(4)
    assert e.status == "insufficient" and e.mean is None and e.n == 4


def test_ewma_and_log_ratio_std():
    assert ewma([4, 4, 4], 0.3) == pytest.approx(4.0)
    assert ewma_levels([10, 0], 0.5) == [10.0, 5.0]
    assert log_ratio_std([4, 4], [4, 4], 0.25) == 0.25
    assert log_ratio_std([1], [1], 0.25) == 0.25
    assert log_ratio_std([1, 2, 4], [1, 1, 1], 0.01) > 0.25
__EOF__

w backend/tests/test_real_modules.py <<'__EOF__'
from fastapi.testclient import TestClient

from brain.main import DEFAULT_DIR, create_app

REAL = ["M02_crm", "M03_funnel", "M05_demand", "M08_capacity"]
DEPENDENTS = ["M03_funnel", "M05_demand", "M08_capacity"]


def test_a1_real_modules_cascade(engine):
    client = TestClient(create_app(engine=engine, modules_dir=DEFAULT_DIR, package="brain.modules",
                                   start_scheduler=False))
    data = client.get("/api/modules").json()
    by_id = {m["id"]: m for m in data["modules"]}
    assert all(by_id[i]["enabled"] for i in REAL)
    assert {u["module_id"] for u in data["menu"]} >= set(REAL)

    preview = client.post("/api/modules/M02_crm/disable?dry_run=true").json()
    assert sorted(preview["impact"]) == sorted(DEPENDENTS)
    client.post("/api/modules/M02_crm/disable")
    data = client.get("/api/modules").json()
    by_id = {m["id"]: m for m in data["modules"]}
    assert not any(by_id[i]["enabled"] for i in REAL)
    assert "M02_crm" in by_id["M03_funnel"]["disabled_reason"]
    assert not {u["module_id"] for u in data["menu"]} & set(REAL)
    assert client.get("/api/M03_funnel/rates").status_code == 503
    assert client.post("/api/modules/M08_capacity/run").status_code == 503
__EOF__

# ====================== docs/DECISIONS.md ======================
if ! grep -q '^## Passo 3' docs/DECISIONS.md 2>/dev/null; then
cat >> docs/DECISIONS.md <<'__EOF__'

## Passo 3 (M03, M05, M08)

| # | Scelta | Alternative | Motivo |
|---|--------|-------------|--------|
| P3-1 | `POST /api/modules/{id}/run` usa `make_runner` direttamente (non `scheduler.run_now`): esegue nel thread della richiesta, anche se lo scheduler non è avviato (test). | `scheduler.run_now` | Funziona senza scheduler sincronizzato; stesso codice del job. |
| P3-2 | Test dei moduli: fixture condivise in `modules/conftest.py` (`db`, `app_client`); le tabelle degli altri moduli si inseriscono nei test via `metadata.tables[...]`, senza import di codice altrui. | Fixture per modulo | Evita duplicazioni. |
| P3-3 | I `dp_*` non vengono ripuliti: ogni run aggiunge righe, si legge l'ultimo run con stato `ok` (`common/dp.latest_run_id`). Viste `*_latest` solo in migrazione (Postgres). | Cancellare i run vecchi | Più semplice; volumi minimi. |
| P3-4 | Campi numerici dei `dp_*` e `time_logs.hours` con `Numeric(asdecimal=False)` (float). | `Decimal` | Niente warning SQLite, meno conversioni. |
| P3-5 | M03: l'età dei lead per entrambi i tassi è quella dalla creazione (`created_at`); parametri `min_lead_age_days` (14) e `min_trial_age_days` (21). «Risolto» = prova, conversione o perdita; una conversione senza `trial_at` conta come prova. | Età dalla prova | Letterale 17.6. |
| P3-6 | M03: `lead_stale` con ultimo contatto (o creazione) di almeno `stale_days`, i più vecchi prima, massimo `stale_max_cards`; confidenza `media`, evidenza `regola`. | Soglia stretta (>) | Differenza irrilevante. |
| P3-7 | M05: serie = settimane dalla prima richiesta del segmento fino all'ultima settimana completa (esclusa quella in corso), con 0 per le settimane senza richieste; «settimane con dati» = lunghezza della serie. L'orizzonte parte dalla settimana in corso. | Solo settimane non vuote | Evita di ignorare i periodi senza domanda. |
| P3-8 | M05: moltiplicatore giornaliero = prodotto dei periodi sovrapposti (filtro per segmento o `NULL`), media sui 7 giorni. σ da log-rapporti a un passo (campione, ddof=1); minimo `min_sigma`. | Massimo dei periodi | Coerente con 17.6. |
| P3-9 | M05: `fallback_weekly_hours` (dict segmento → ore) è scritto da M05 stesso come righe con `status='fallback'` e q10=q50=q90; M08 le usa come stima senza intervallo. | M08 legge la config di M05 | Nessuna dipendenza tra moduli. |
| P3-10 | M08: «ore già fatte» dei contenuti = time_logs da lunedì a ieri (oggi escluso); giorni lavorativi = giorni con `h_max > 0`, contati da oggi a domenica. `Σ H` = somma di `min(h_soft, h_max)` dei giorni lavorativi. | Includere oggi | Il piano non cambia mentre si registra. |
| P3-11 | M08: lezioni di oggi = `scheduled` e `done` (non `cancelled`), ore contate una volta per lezione. Giorno di riposo con lezioni: preparazione e amministrazione calcolate, contenuti 0, avvisi `rest_day_lessons` e `overload`. | Solo `scheduled` | Il piano resta valido a lezione chiusa. |
| P3-12 | M08: guardrail = media giornaliera di 7 giorni (categorie in `non_work_categories` escluse: `rest`, `study_own`) maggiore della media di `h_soft` in ciascuna delle ultime `wellbeing_weeks` (3) settimane. | Solo giorni lavorativi | Letterale 17.6. |
| P3-13 | M08: capacità `C` usa `Σ h_soft` dei 7 giorni e amministrazione = `admin_hours_per_lesson_day` × giorni lavorativi; domanda `D` = somma dei quantili dei segmenti della settimana in corso (approssimazione). Senza M05 (spento, senza run o senza stime) nessuna card. | Somma esatta delle distribuzioni | Più semplice. |
| P3-14 | M08: `dp_capacity_plan` ha righe `lesson_teach`, `lesson_prep`, `admin_comms` e `content` (aggregato, non in tassonomia); nessuna riga «totale» (si somma). | Riga `total` | Evita doppi conteggi. |
| P3-15 | M08: categorie di tempo validate contro le tassonomie; se non ancora seminate da M02 si accettano codici ben formati. Archiviate: solo se esiste già un dato per quel giorno e categoria. | Rifiutare sempre | Primo avvio senza seed. |
| P3-16 | M08: `content_categories` e `non_work_categories` sono parametri di configurazione. `weeks_per_month` = 4,345 è costante. | Parametri | La formula è definita nello SPEC. |
| P3-17 | `Module.recommend(ctx)` implementato in M03 e M08 (non ancora chiamato: lo userà M12); gli oggetti `Recommendation` non vengono salvati in tabella. | Salvataggio subito | Compito di M12. |
| P3-18 | Le config dei moduli si leggono per duck typing (`ctx.config`): la classe caricata dal registry non coincide con quella importata normalmente. | `isinstance` | Evita falsi negativi. |
__EOF__
echo "OK   docs/DECISIONS.md (aggiunta)"
else
  echo "SKIP docs/DECISIONS.md (sezione Passo 3 già presente)"
fi
# FINE SCRIPT