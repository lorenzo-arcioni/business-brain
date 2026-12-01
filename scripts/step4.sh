#!/usr/bin/env bash
# Passo 4: M09 Fisco (lite), M11 Decision Journal, M12 Recommendation Engine. Eseguire dalla radice del repo.
set -euo pipefail

w() { mkdir -p "$(dirname "$1")"; if [ -e "$1" ] && [ "${FORCE:-0}" != 1 ]; then echo "SKIP $1"; cat >/dev/null; else cat >"$1"; echo "OK   $1"; fi; }

B=backend/src/brain
M9=$B/modules/m09_fiscal
M11=$B/modules/m11_journal
M12=$B/modules/m12_recommender

# ====================== M09 Fisco ======================
w $M9/__init__.py <<'__EOF__'
"""M09 Guardrail fiscale (lite)."""
__EOF__

w $M9/module.yaml <<'__EOF__'
id: M09_fiscal
name: Guardrail fiscale
version: 0.1.0
layer: decision
depends_on: [M02_crm]
optional_deps: []
consumes: []
provides: [dp.fiscal_projection]
tables_owned: [dp_fiscal_projection]
schedule: daily 04:30
feature_flag: modules.M09_fiscal.enabled
degraded_mode: nessuna modalità degradata
recommenders: [fiscal_alert, fiscal_config_missing]
config_schema: config_schema.py
ui: {route: /fisco, label: Fisco, order: 50}
__EOF__

w $M9/config_schema.py <<'__EOF__'
from brain.core.config_plane import ModuleConfig, Param


class FiscalConfig(ModuleConfig):
    stay_threshold_eur: float = Param(85000.0, min=1, max=10_000_000, unit="€", group="Soglie",
        label="Soglia di permanenza (ricavi incassati)",
        help="Valore di riferimento da confermare con il commercialista. [IPOTESI]")
    exit_threshold_eur: float = Param(100000.0, min=1, max=10_000_000, unit="€", group="Soglie",
        label="Soglia di uscita immediata", help="Da confermare con il commercialista. [IPOTESI]")
    profitability_coefficient: float | None = Param(None, group="Aliquote", widget="optional_number",
        label="Coefficiente di redditività (0-1)", help="Non impostato finché non lo confermi col commercialista.")
    tax_rate: float | None = Param(None, group="Aliquote", widget="optional_number",
        label="Aliquota imposta sostitutiva (0-1)", help="Non impostata finché non la confermi.")
    contribution_rate: float | None = Param(None, group="Aliquote", widget="optional_number",
        label="Aliquota contributi (0-1)", help="Non impostata finché non la confermi.")
    alert_levels: list[float] = Param([0.7, 0.9, 1.0], min=0.01, max=2.0, group="Allerte",
        label="Livelli di allerta (quota della soglia di permanenza)")
    bootstrap_n: int = Param(5000, min=100, max=100000, group="Proiezione", label="Estrazioni del bootstrap")
    window_weeks: int = Param(8, min=2, max=52, unit="settimane", group="Proiezione",
        label="Settimane di incassi usate per la proiezione")
    seed: int = Param(42, min=0, max=2147483647, group="Proiezione", label="Seme del generatore casuale")

    def cross_validate(self) -> None:
        if self.exit_threshold_eur < self.stay_threshold_eur:
            raise ValueError("La soglia di uscita non può essere inferiore a quella di permanenza")
        c = self.profitability_coefficient
        if c is not None and not 0 < c <= 1:
            raise ValueError("Il coefficiente di redditività deve stare in (0, 1]")
        for name in ("tax_rate", "contribution_rate"):
            v = getattr(self, name)
            if v is not None and not 0 <= v <= 1:
                raise ValueError(f"{name}: valore fuori dall'intervallo [0, 1]")
        if not self.alert_levels or self.alert_levels != sorted(self.alert_levels):
            raise ValueError("I livelli di allerta devono essere almeno uno e in ordine crescente")
__EOF__

w $M9/models.py <<'__EOF__'
from __future__ import annotations

from sqlalchemy import Column, ForeignKey, Integer, Table, Text, Uuid

from brain.common.dp import Num
from brain.core.db import JSONType, metadata

dp_fiscal_projection = Table(
    "dp_fiscal_projection", metadata,
    Column("run_id", Uuid, ForeignKey("model_runs.id"), nullable=False, index=True),
    Column("year", Integer, nullable=False), Column("collected_eur", Num),
    Column("projected_eur", JSONType), Column("reserve_eur", Num),
    Column("thresholds", JSONType), Column("status", Text, nullable=False),
)
__EOF__

w $M9/service.py <<'__EOF__'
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
__EOF__

w $M9/recommenders.py <<'__EOF__'
from __future__ import annotations

from typing import Any

from brain.common.types import Evidence, Recommendation
from brain.modules.m09_fiscal.config_schema import FiscalConfig

MODULE_ID = "M09_fiscal"
TEMPLATE_LEVEL = "Hai incassato {collected} € nell'anno: oltre il {level}% della soglia di permanenza ({threshold} €)."
TEMPLATE_Q90 = "La proiezione prudente (q90) a fine anno è {q90} € e supera la soglia di permanenza di {threshold} €."
TEMPLATE_EXIT = "Hai superato la soglia di uscita immediata ({threshold} €): {collected} € incassati."
TEMPLATE_MISSING = "Parametri fiscali mancanti: {names}."
ACTION_BLOCKING = "Parlane con il commercialista prima di accettare nuove lezioni."
ACTION_WATCH = "Tieni sotto controllo gli incassi e parlane con il commercialista."
ACTION_MISSING = "Imposta i parametri in Impostazioni (valori da confermare con il commercialista)."


def _eur(x: float) -> str:
    return f"{x:,.0f}".replace(",", ".")


def fiscal_recommendations(proj: dict[str, Any], cfg: FiscalConfig) -> list[Recommendation]:
    out: list[Recommendation] = []
    th, collected = proj["thresholds"], proj["collected_eur"]
    stay = th["stay"]["eur"]
    base = [Evidence(label="Incassato nell'anno (€)", value=_eur(collected)),
            Evidence(label="Soglia di permanenza (€)", value=_eur(stay))]
    pj = proj["projected_eur"]
    if pj["status"] == "ok":
        base.append(Evidence(label="Proiezione a fine anno q10-q50-q90 (€)",
                             value=f"{_eur(pj['q10'])} - {_eur(pj['q50'])} - {_eur(pj['q90'])}",
                             estimate=None))
    for a in th["alerts"]:
        if a["code"] == "level":
            title = TEMPLATE_LEVEL.format(collected=_eur(collected), level=round(a["level"] * 100), threshold=_eur(stay))
            key, conf, ev = f"fiscal_alert:level:{a['level']}", "alta", "regola"
        elif a["code"] == "exit_reached":
            title = TEMPLATE_EXIT.format(threshold=_eur(th["exit"]["eur"]), collected=_eur(collected))
            key, conf, ev = "fiscal_alert:exit", "alta", "regola"
        else:
            title = TEMPLATE_Q90.format(q90=_eur(pj["q90"]), threshold=_eur(stay))
            key, conf, ev = "fiscal_alert:q90", "media", "osservazionale"
        out.append(Recommendation(
            module_id=MODULE_ID, kind="fiscal_alert", dedup_key=key, title=title,
            action=ACTION_BLOCKING if a["blocking"] else ACTION_WATCH, rationale=base,
            effort_hours=0.5, confidence=conf, evidence_type=ev,  # type: ignore[arg-type]
            urgency_days=7, reversible=False, blocking=a["blocking"]))
    if proj["missing_params"]:
        out.append(Recommendation(
            module_id=MODULE_ID, kind="fiscal_config_missing", dedup_key="fiscal_config_missing",
            title=TEMPLATE_MISSING.format(names=", ".join(proj["missing_params"])), action=ACTION_MISSING,
            rationale=[Evidence(label="Parametri non impostati", value=", ".join(proj["missing_params"]))],
            effort_hours=0.25, confidence="alta", evidence_type="regola"))
    return out
__EOF__

w $M9/router.py <<'__EOF__'
from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Request

from brain.modules.m09_fiscal import service

router = APIRouter(tags=["fiscal"])


@router.get("/projection")
def get_projection(request: Request) -> Any:
    """Calcolo al momento con la configurazione attuale."""
    cfg = request.app.state.plane.snapshot(service.MODULE_ID)
    with request.app.state.engine.connect() as conn:
        return service.build_projection(conn, cfg, service.local_today())


@router.get("/snapshot")
def get_snapshot(request: Request) -> Any:
    """Ultimo prodotto-dati salvato dal job."""
    with request.app.state.engine.connect() as conn:
        return service.read_snapshot(conn)
__EOF__

w $M9/module.py <<'__EOF__'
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
__EOF__

w $M9/tests/__init__.py <<'__EOF__'
"""Test di M09."""
__EOF__

w $M9/tests/test_fiscal.py <<'__EOF__'
from __future__ import annotations

import uuid
from datetime import date, timedelta

import numpy as np
import pytest

from brain.core.db import metadata
from brain.modules.m09_fiscal.config_schema import FiscalConfig
from brain.modules.m09_fiscal.recommenders import fiscal_recommendations
from brain.modules.m09_fiscal.service import (
    build_projection, collected_ytd, fiscal_alerts, reserve_amount, simulate_additional,
)

pytestmark = pytest.mark.filterwarnings("ignore::sqlalchemy.exc.SAWarning")
TODAY = date(2026, 12, 1)


def add_payment(db, day: date, amount: float) -> None:
    with db.begin() as c:
        c.execute(metadata.tables["payments"].insert().values(student_id=uuid.uuid4(), paid_on=day,
                                                              amount_eur=amount))


def test_a7_reserve():
    assert reserve_amount(10000, 0.78, 0.05, 0.26) == 2418
    assert reserve_amount(10000, None, 0.05, 0.26) is None


def test_cash_basis_calendar_year(db):
    add_payment(db, date(2026, 12, 31), 100)
    add_payment(db, date(2027, 1, 1), 40)
    with db.connect() as c:
        assert collected_ytd(c, 2026) == 100 and collected_ytd(c, 2027) == 40


def test_insufficient_without_params_and_with_params(db):
    add_payment(db, date(2026, 3, 1), 10000)
    with db.connect() as c:
        p = build_projection(c, FiscalConfig(), TODAY)
        assert p["status"] == "insufficient" and p["reserve_eur"] is None and len(p["missing_params"]) == 3
        cfg = FiscalConfig(profitability_coefficient=0.78, tax_rate=0.05, contribution_rate=0.26)
        q = build_projection(c, cfg, TODAY)
    assert q["status"] == "ok" and q["reserve_eur"] == 2418 and q["collected_eur"] == 10000


def test_projection_deterministic_and_reproducible(db):
    for k in range(8):  # 8 lunedì consecutivi prima della settimana in corso (30/11)
        add_payment(db, date(2026, 10, 5) + timedelta(days=7 * k), 100)
    with db.connect() as c:
        p = build_projection(c, FiscalConfig(), TODAY)
    pj = p["projected_eur"]
    assert p["collected_eur"] == 800 and pj["status"] == "ok"
    assert pj["q10"] == pj["q50"] == pj["q90"] == pytest.approx(1228.57, abs=0.01)  # 800 + 4 sett. + 2/7
    assert pj["estimate"]["n"] == 8
    w = [0.0, 100.0, 200.0, 50.0]
    a, b = simulate_additional(w, 30, 1000, 42), simulate_additional(w, 30, 1000, 42)
    assert a is not None and b is not None and np.array_equal(a, b)
    other = simulate_additional(w, 30, 1000, 7)
    assert other is not None and not np.array_equal(a, other)
    assert simulate_additional([0.0, 0.0], 30, 100, 42) is None


def test_alert_levels():
    lv = [0.7, 0.9, 1.0]
    assert fiscal_alerts(600, None, 1000, 2000, lv) == []
    assert fiscal_alerts(700, None, 1000, 2000, lv) == [{"code": "level", "level": 0.7, "blocking": False}]
    assert fiscal_alerts(950, None, 1000, 2000, lv)[0]["level"] == 0.9
    top = fiscal_alerts(1000, None, 1000, 2000, lv)
    assert top == [{"code": "level", "level": 1.0, "blocking": True}]
    q = fiscal_alerts(500, 1100, 1000, 2000, lv)
    assert q == [{"code": "q90_over", "blocking": True}]


def test_recommenders_blocking_and_missing(db):
    add_payment(db, date(2026, 3, 1), 1200)
    cfg = FiscalConfig(stay_threshold_eur=1000, exit_threshold_eur=2000)
    with db.connect() as c:
        recs = fiscal_recommendations(build_projection(c, cfg, TODAY), cfg)
    assert {(r.kind, r.blocking) for r in recs} == {("fiscal_alert", True), ("fiscal_config_missing", False)}
    assert all(r.title and r.action for r in recs)


def test_optional_params_in_config_plane(app_client):
    key = "/api/config/M09_fiscal.tax_rate"
    values = app_client.get("/api/config").json()["values"]
    assert "M09_fiscal.tax_rate" in values and values["M09_fiscal.tax_rate"] is None
    schema = app_client.get("/api/config/schema").json()["properties"]["M09_fiscal"]["properties"]["tax_rate"]
    assert "anyOf" in schema and schema["widget"] == "optional_number"
    assert app_client.put(key, json={"value": 0.05}).status_code == 200
    assert app_client.get("/api/config").json()["values"]["M09_fiscal.tax_rate"] == 0.05
    assert app_client.put(key, json={"value": 1.5}).status_code == 422
    assert app_client.put(key, json={"value": None}).status_code == 200
    assert app_client.get("/api/config").json()["values"]["M09_fiscal.tax_rate"] is None


def test_run_and_snapshot(app_client):
    r = app_client.post("/api/modules/M09_fiscal/run")
    assert r.status_code == 200 and r.json()["status"] == "ok", r.text
    snap = app_client.get("/api/M09_fiscal/snapshot").json()
    assert snap["row"]["year"] == date.today().year and snap["row"]["status"] == "insufficient"
    assert app_client.get("/api/M09_fiscal/projection").json()["collected_eur"] == 0
__EOF__

# ====================== M11 Decision Journal ======================
w $M11/__init__.py <<'__EOF__'
"""M11 Decision Journal."""
__EOF__

w $M11/module.yaml <<'__EOF__'
id: M11_journal
name: Decision Journal
version: 0.1.0
layer: decision
depends_on: []
optional_deps: []
consumes: []
provides: []
tables_owned: [decisions]
schedule: manual
feature_flag: modules.M11_journal.enabled
degraded_mode: nessuna modalità degradata
recommenders: []
config_schema: config_schema.py
ui: {route: /journal, label: Journal, order: 60}
__EOF__

w $M11/config_schema.py <<'__EOF__'
from brain.core.config_plane import ModuleConfig, Param


class JournalConfig(ModuleConfig):
    min_decisions_for_brier: int = Param(1, min=1, max=100, label="Decisioni minime per il punteggio di Brier",
                                         group="Calibrazione")
__EOF__

w $M11/models.py <<'__EOF__'
from __future__ import annotations

import uuid

from sqlalchemy import Boolean, CheckConstraint, Column, Date, Numeric, Table, Text, Uuid

from brain.common.timeutils import utc_now
from brain.core.db import TS, metadata

decisions = Table(
    "decisions", metadata,
    Column("id", Uuid, primary_key=True, default=uuid.uuid4),
    Column("created_at", TS, nullable=False, default=utc_now),
    Column("question", Text, nullable=False), Column("chosen", Text, nullable=False),
    Column("hypothesis", Text), Column("predicted_prob", Numeric(3, 2, asdecimal=False)),
    Column("horizon_on", Date), Column("outcome", Boolean), Column("resolved_at", TS),
    Column("recommendation_id", Uuid),
    CheckConstraint("predicted_prob BETWEEN 0 AND 1", name="ck_decisions_prob"),
)
__EOF__

w $M11/schemas.py <<'__EOF__'
from __future__ import annotations

import uuid
from datetime import date

from pydantic import BaseModel, Field


class DecisionIn(BaseModel):
    question: str = Field(min_length=1)
    chosen: str = Field(min_length=1)
    hypothesis: str | None = None
    predicted_prob: float | None = Field(default=None, ge=0, le=1)
    horizon_on: date | None = None
    recommendation_id: uuid.UUID | None = None


class DecisionPatch(BaseModel):
    question: str | None = Field(default=None, min_length=1)
    chosen: str | None = Field(default=None, min_length=1)
    hypothesis: str | None = None
    predicted_prob: float | None = Field(default=None, ge=0, le=1)
    horizon_on: date | None = None


class ResolveIn(BaseModel):
    outcome: bool
__EOF__

w $M11/service.py <<'__EOF__'
"""M11: decisioni, chiusura con esito e punteggio di Brier."""
from __future__ import annotations

import uuid
from collections.abc import Sequence
from datetime import datetime
from typing import Any

from sqlalchemy import Connection, delete, insert, select, update

from brain.common.stats import insufficient
from brain.common.timeutils import as_utc, utc_now
from brain.common.types import Estimate
from brain.modules.m11_journal.models import decisions as D


class NotFound(Exception):
    pass


class Conflict(Exception):
    pass


def _out(r: Any) -> dict[str, Any]:
    d = dict(r)
    if d["predicted_prob"] is not None:
        d["predicted_prob"] = float(d["predicted_prob"])
    for k in ("created_at", "resolved_at"):
        if d[k] is not None:
            d[k] = as_utc(d[k])
    return d


def get_decision(conn: Connection, did: uuid.UUID) -> dict[str, Any]:
    r = conn.execute(select(D).where(D.c.id == did)).mappings().first()
    if r is None:
        raise NotFound("Decisione non trovata")
    return _out(r)


def list_decisions(conn: Connection, resolved: bool | None = None) -> list[dict[str, Any]]:
    q = select(D).order_by(D.c.created_at.desc())
    if resolved is True:
        q = q.where(D.c.resolved_at.is_not(None))
    elif resolved is False:
        q = q.where(D.c.resolved_at.is_(None))
    return [_out(r) for r in conn.execute(q).mappings()]


def create_decision(conn: Connection, *, question: str, chosen: str, hypothesis: str | None = None,
                    predicted_prob: float | None = None, horizon_on: Any = None,
                    recommendation_id: uuid.UUID | None = None, now: datetime | None = None) -> dict[str, Any]:
    did = uuid.uuid4()
    conn.execute(insert(D).values(
        id=did, created_at=now or utc_now(), question=question, chosen=chosen, hypothesis=hypothesis,
        predicted_prob=predicted_prob, horizon_on=horizon_on, recommendation_id=recommendation_id))
    return get_decision(conn, did)


def record_feedback_decision(conn: Connection, *, question: str, chosen: str, hypothesis: str | None,
                             recommendation_id: uuid.UUID, now: datetime | None = None) -> dict[str, Any]:
    """Voce del Journal per una risposta a una raccomandazione (senza probabilità né esito)."""
    return create_decision(conn, question=question, chosen=chosen, hypothesis=hypothesis,
                           recommendation_id=recommendation_id, now=now)


def update_decision(conn: Connection, did: uuid.UUID, fields: dict[str, Any]) -> dict[str, Any]:
    if get_decision(conn, did)["resolved_at"] is not None:
        raise Conflict("La decisione è già chiusa")
    if fields:
        conn.execute(update(D).where(D.c.id == did).values(**fields))
    return get_decision(conn, did)


def resolve_decision(conn: Connection, did: uuid.UUID, outcome: bool, now: datetime | None = None) -> dict[str, Any]:
    if get_decision(conn, did)["resolved_at"] is not None:
        raise Conflict("La decisione è già chiusa")
    conn.execute(update(D).where(D.c.id == did).values(outcome=outcome, resolved_at=now or utc_now()))
    return get_decision(conn, did)


def delete_decision(conn: Connection, did: uuid.UUID) -> None:
    get_decision(conn, did)
    conn.execute(delete(D).where(D.c.id == did))


def brier(pairs: Sequence[tuple[float, bool]]) -> float | None:
    """Media di (probabilità prevista - esito)^2; None senza coppie."""
    if not pairs:
        return None
    return sum((p - (1.0 if o else 0.0)) ** 2 for p, o in pairs) / len(pairs)


def calibration(conn: Connection, min_n: int = 1) -> dict[str, Any]:
    q = select(D.c.predicted_prob, D.c.outcome).where(D.c.outcome.is_not(None), D.c.predicted_prob.is_not(None))
    pairs = [(float(r.predicted_prob), bool(r.outcome)) for r in conn.execute(q)]
    b = brier(pairs)
    est = Estimate(mean=b, n=len(pairs), status="ok") if b is not None and len(pairs) >= min_n \
        else insufficient(len(pairs))
    return {"brier": est.model_dump(), "n": len(pairs)}
__EOF__

w $M11/router.py <<'__EOF__'
from __future__ import annotations

import uuid
from collections.abc import Callable
from typing import Any

from fastapi import APIRouter, HTTPException, Request
from sqlalchemy import Connection

from brain.modules.m11_journal import service as svc
from brain.modules.m11_journal.schemas import DecisionIn, DecisionPatch, ResolveIn

router = APIRouter(tags=["journal"])
MODULE_ID = "M11_journal"


def _call(request: Request, fn: Callable[[Connection], Any]) -> Any:
    try:
        with request.app.state.engine.begin() as conn:
            return fn(conn)
    except svc.NotFound as e:
        raise HTTPException(404, str(e)) from e
    except svc.Conflict as e:
        raise HTTPException(409, str(e)) from e


@router.post("/decisions", status_code=201)
def post_decision(body: DecisionIn, request: Request) -> Any:
    return _call(request, lambda c: svc.create_decision(c, **body.model_dump()))


@router.get("/decisions")
def get_decisions(request: Request, resolved: bool | None = None) -> Any:
    return _call(request, lambda c: svc.list_decisions(c, resolved))


@router.get("/decisions/{decision_id}")
def get_decision(decision_id: uuid.UUID, request: Request) -> Any:
    return _call(request, lambda c: svc.get_decision(c, decision_id))


@router.patch("/decisions/{decision_id}")
def patch_decision(decision_id: uuid.UUID, body: DecisionPatch, request: Request) -> Any:
    return _call(request, lambda c: svc.update_decision(c, decision_id, body.model_dump(exclude_unset=True)))


@router.post("/decisions/{decision_id}/resolve")
def resolve(decision_id: uuid.UUID, body: ResolveIn, request: Request) -> Any:
    return _call(request, lambda c: svc.resolve_decision(c, decision_id, body.outcome))


@router.delete("/decisions/{decision_id}")
def remove(decision_id: uuid.UUID, request: Request) -> Any:
    _call(request, lambda c: svc.delete_decision(c, decision_id))
    return {"deleted": str(decision_id)}


@router.get("/calibration")
def get_calibration(request: Request) -> Any:
    cfg = request.app.state.plane.snapshot(MODULE_ID)
    return _call(request, lambda c: svc.calibration(c, cfg.min_decisions_for_brier))
__EOF__

w $M11/module.py <<'__EOF__'
from __future__ import annotations

from typing import Any

from brain.core.scheduler import RunContext
from brain.modules.m11_journal import service


class Module:
    def run(self, ctx: RunContext) -> dict[str, Any]:
        min_n = int(getattr(ctx.config, "min_decisions_for_brier", 1))
        with ctx.engine.connect() as conn:
            return service.calibration(conn, min_n)
__EOF__

w $M11/tests/__init__.py <<'__EOF__'
"""Test di M11."""
__EOF__

w $M11/tests/test_journal.py <<'__EOF__'
from __future__ import annotations

import uuid

import pytest

from brain.modules.m11_journal import service
from brain.modules.m11_journal.service import brier

pytestmark = pytest.mark.filterwarnings("ignore::sqlalchemy.exc.SAWarning")
P = "/api/M11_journal"


def test_a6_brier_pure():
    assert brier([(0.8, True), (0.6, False), (0.3, False)]) == pytest.approx(0.1633, abs=1e-4)
    assert brier([]) is None


def new(client, prob: float | None, q: str = "q") -> str:
    body = {"question": q, "chosen": "a"} | ({"predicted_prob": prob} if prob is not None else {})
    r = client.post(f"{P}/decisions", json=body)
    assert r.status_code == 201, r.text
    return r.json()["id"]


def test_calibration_through_api(app_client):
    empty = app_client.get(f"{P}/calibration").json()
    assert empty["n"] == 0 and empty["brier"]["status"] == "insufficient" and empty["brier"]["mean"] is None
    for prob, outcome in ((0.8, True), (0.6, False), (0.3, False)):
        did = new(app_client, prob)
        assert app_client.post(f"{P}/decisions/{did}/resolve", json={"outcome": outcome}).status_code == 200
    plain = new(app_client, None)  # senza probabilità: non entra nel Brier
    app_client.post(f"{P}/decisions/{plain}/resolve", json={"outcome": True})
    cal = app_client.get(f"{P}/calibration").json()
    assert cal["n"] == 3 and cal["brier"]["status"] == "ok" and cal["brier"]["n"] == 3
    assert cal["brier"]["mean"] == pytest.approx(0.1633, abs=1e-4)


def test_crud_and_validation(app_client):
    did = new(app_client, 0.5, "scelta")
    assert app_client.patch(f"{P}/decisions/{did}", json={"hypothesis": "ipotesi"}).json()["hypothesis"] == "ipotesi"
    assert app_client.post(f"{P}/decisions", json={"question": "q", "chosen": "a", "predicted_prob": 1.5}).status_code == 422
    assert app_client.post(f"{P}/decisions", json={"question": "", "chosen": "a"}).status_code == 422
    assert app_client.post(f"{P}/decisions/{did}/resolve", json={"outcome": True}).status_code == 200
    assert app_client.post(f"{P}/decisions/{did}/resolve", json={"outcome": True}).status_code == 409
    assert app_client.patch(f"{P}/decisions/{did}", json={"question": "x"}).status_code == 409
    assert len(app_client.get(f"{P}/decisions", params={"resolved": True}).json()) == 1
    assert app_client.delete(f"{P}/decisions/{did}").status_code == 200
    assert app_client.get(f"{P}/decisions/{did}").status_code == 404


def test_record_feedback_decision(db):
    rid = uuid.uuid4()
    with db.begin() as c:
        d = service.record_feedback_decision(c, question="Titolo", chosen="eseguita", hypothesis=None,
                                             recommendation_id=rid)
    assert d["recommendation_id"] == rid and d["predicted_prob"] is None and d["outcome"] is None


def test_run_job(app_client):
    r = app_client.post("/api/modules/M11_journal/run")
    assert r.status_code == 200 and r.json()["status"] == "ok", r.text
__EOF__

# ====================== M12 Recommendation Engine ======================
w $M12/__init__.py <<'__EOF__'
"""M12 Recommendation Engine."""
__EOF__

w $M12/module.yaml <<'__EOF__'
id: M12_recommender
name: Recommendation Engine
version: 0.1.0
layer: decision
depends_on: [M11_journal]
optional_deps: [M03_funnel, M08_capacity, M09_fiscal]
consumes: []
provides: []
tables_owned: [recommendations]
schedule: daily 05:45
feature_flag: modules.M12_recommender.enabled
degraded_mode: mostra le raccomandazioni dei moduli disponibili
recommenders: []
config_schema: config_schema.py
ui: {route: "/", label: Briefing, order: 1}
__EOF__

w $M12/config_schema.py <<'__EOF__'
from brain.core.config_plane import ModuleConfig, Param


class RecommenderConfig(ModuleConfig):
    max_actions: int = Param(3, min=1, max=10, label="Azioni nel briefing", group="Briefing")
    max_missing: int = Param(2, min=0, max=5, label="Card «dato mancante» nel briefing", group="Briefing")
    cooldown_days: int = Param(14, min=0, max=90, unit="giorni", group="Ranking",
                               label="Giorni di silenzio dopo un rifiuto o un'azione ignorata")
    accepted_dedup_days: int = Param(7, min=0, max=90, unit="giorni", group="Ranking",
                                     label="Giorni senza ripetere una card già eseguita")
    base_priority: float = Param(1.0, min=0.01, max=1000, group="Ranking",
                                 label="Priorità di base (card senza valore atteso)")
    weight_high: float = Param(1.0, min=0, max=2, group="Ranking", label="Peso confidenza alta")
    weight_medium: float = Param(0.8, min=0, max=2, group="Ranking", label="Peso confidenza media")
    weight_low: float = Param(0.5, min=0, max=2, group="Ranking", label="Peso confidenza bassa")
    alert_kinds: list[str] = Param(["fiscal_alert", "overload"], group="Briefing",
                                   label="Tipi di card mostrati come allarmi")
    lessons_window_days: int = Param(14, min=1, max=90, unit="giorni", group="Dati mancanti",
                                     label="Finestra per «nessuna lezione registrata»")
__EOF__

w $M12/models.py <<'__EOF__'
from __future__ import annotations

import uuid

from sqlalchemy import Boolean, CheckConstraint, Column, Index, Integer, Numeric, Table, Text, Uuid, text

from brain.common.dp import Num
from brain.common.timeutils import utc_now
from brain.core.db import TS, JSONType, metadata

recommendations = Table(
    "recommendations", metadata,
    Column("id", Uuid, primary_key=True, default=uuid.uuid4),
    Column("module_id", Text, nullable=False), Column("kind", Text, nullable=False),
    Column("dedup_key", Text, nullable=False),
    Column("created_at", TS, nullable=False, default=utc_now), Column("expires_at", TS),
    Column("title", Text, nullable=False), Column("action", Text, nullable=False),
    Column("rationale", JSONType, nullable=False), Column("expected_value", JSONType),
    Column("effort_hours", Numeric(4, 2, asdecimal=False), nullable=False, default=0),
    Column("confidence", Text, nullable=False), Column("evidence_type", Text, nullable=False),
    Column("urgency_days", Integer),
    Column("reversible", Boolean, nullable=False, default=True), Column("blocking", Boolean, nullable=False, default=False),
    Column("status", Text, nullable=False, default="new"),
    Column("status_at", TS),  # istante dell'ultima risposta (serve al periodo di silenzio)
    Column("feedback_note", Text), Column("score", Num),
    Column("config_version", Integer), Column("module_version", Text),
    CheckConstraint("confidence IN ('alta','media','bassa','insufficiente')", name="ck_recs_confidence"),
    CheckConstraint("evidence_type IN ('osservazionale','sperimentale','regola')", name="ck_recs_evidence"),
    CheckConstraint("status IN ('new','accepted','ignored','disagreed','expired')", name="ck_recs_status"),
    Index("uq_recommendations_active_dedup", "dedup_key", unique=True,
          postgresql_where=text("status = 'new'"), sqlite_where=text("status = 'new'")),
)
__EOF__

w $M12/service.py <<'__EOF__'
"""M12: ranking, deduplica, persistenza, feedback e briefing. Legge altri moduli solo via SQL sul metadata."""
from __future__ import annotations

import uuid
from datetime import datetime, timedelta
from typing import Any

from sqlalchemy import Connection, insert, select, update

from brain.common.dp import get_table, latest_run_id
from brain.common.timeutils import as_utc
from brain.common.types import Recommendation
from brain.core.db import module_state
from brain.modules.m12_recommender.config_schema import RecommenderConfig
from brain.modules.m12_recommender.models import recommendations as R

MODULE_ID = "M12_recommender"
CHOSEN = {"accepted": "eseguita", "ignored": "ignorata", "disagreed": "non d'accordo"}


class NotFound(Exception):
    pass


class Conflict(Exception):
    pass


# ---- ranking ----
def score(rec: Recommendation, cfg: RecommenderConfig) -> float | None:
    """S = (VA / max(sforzo, 0,25)) x w_conf x w_urg; senza VA: priorità_base x w_conf x w_urg."""
    w_conf = {"alta": cfg.weight_high, "media": cfg.weight_medium, "bassa": cfg.weight_low}.get(rec.confidence)
    if w_conf is None:  # insufficiente: fuori dalla classifica
        return None
    w_urg = 1.0 if rec.urgency_days is None else 1 + 1 / (1 + max(rec.urgency_days, 0))
    ev = rec.expected_value
    if ev is not None and ev.mean is not None:
        return ev.mean / max(rec.effort_hours, 0.25) * w_conf * w_urg
    return cfg.base_priority * w_conf * w_urg


def rank(recs: list[Recommendation], cfg: RecommenderConfig, now: datetime) -> list[tuple[Recommendation, float]]:
    """Scarta scadute e insufficienti, tiene una sola card per dedup_key; blocking in cima, poi punteggio."""
    now = as_utc(now)
    best: dict[str, tuple[Recommendation, float]] = {}
    for r in recs:
        if r.expires_at is not None and as_utc(r.expires_at) <= now:
            continue
        s = score(r, cfg)
        if s is None:
            continue
        cur = best.get(r.dedup_key)
        if cur is None or (r.blocking, s) > (cur[0].blocking, cur[1]):
            best[r.dedup_key] = (r, s)
    return sorted(best.values(), key=lambda x: (not x[0].blocking, -x[1], x[0].dedup_key))


def suppressed_keys(conn: Connection, cfg: RecommenderConfig, now: datetime) -> set[str]:
    now = as_utc(now)
    cut_ignored = now - timedelta(days=cfg.cooldown_days)
    cut_accepted = now - timedelta(days=cfg.accepted_dedup_days)
    out: set[str] = set()
    q = select(R.c.dedup_key, R.c.status, R.c.status_at).where(
        R.c.status.in_(("ignored", "disagreed", "accepted")), R.c.status_at.is_not(None))
    for r in conn.execute(q):
        at = as_utc(r.status_at)
        if (r.status in ("ignored", "disagreed") and at > cut_ignored) or (r.status == "accepted" and at > cut_accepted):
            out.add(r.dedup_key)
    return out


# ---- persistenza ----
def _values(rec: Recommendation, s: float, config_version: int | None) -> dict[str, Any]:
    return {
        "module_id": rec.module_id, "kind": rec.kind, "dedup_key": rec.dedup_key, "expires_at": rec.expires_at,
        "title": rec.title, "action": rec.action, "rationale": [e.model_dump(mode="json") for e in rec.rationale],
        "expected_value": rec.expected_value.model_dump() if rec.expected_value else None,
        "effort_hours": rec.effort_hours, "confidence": rec.confidence, "evidence_type": rec.evidence_type,
        "urgency_days": rec.urgency_days, "reversible": rec.reversible, "blocking": rec.blocking,
        "score": s, "config_version": config_version, "module_version": rec.module_version,
    }


def store_candidates(conn: Connection, cfg: RecommenderConfig, recs: list[Recommendation], now: datetime,
                     config_version: int | None = None) -> int:
    """Upsert su dedup_key fra le card «new»; le card «new» non più proposte passano a «expired»."""
    now = as_utc(now)
    hidden = suppressed_keys(conn, cfg, now)
    ranked = [(r, s) for r, s in rank(recs, cfg, now) if r.dedup_key not in hidden]
    active = {r.dedup_key: r.id for r in conn.execute(select(R.c.id, R.c.dedup_key).where(R.c.status == "new"))}
    for rec, s in ranked:
        vals = _values(rec, s, config_version)
        if rec.dedup_key in active:
            conn.execute(update(R).where(R.c.id == active[rec.dedup_key]).values(**vals))
        else:
            conn.execute(insert(R).values(id=uuid.uuid4(), created_at=now, status="new", **vals))
    keep = {r.dedup_key for r, _ in ranked}
    for key, rid in active.items():
        if key not in keep:
            conn.execute(update(R).where(R.c.id == rid).values(status="expired", status_at=now))
    return len(ranked)


def row_out(r: Any) -> dict[str, Any]:
    d = dict(r)
    d["effort_hours"] = float(d["effort_hours"])
    d["score"] = None if d["score"] is None else float(d["score"])
    for k in ("created_at", "expires_at", "status_at"):
        if d[k] is not None:
            d[k] = as_utc(d[k])
    return d


def list_recommendations(conn: Connection, status: str | None = None) -> list[dict[str, Any]]:
    q = select(R).order_by(R.c.created_at.desc())
    if status:
        q = q.where(R.c.status == status)
    return [row_out(r) for r in conn.execute(q).mappings()]


def active_rows(conn: Connection) -> list[dict[str, Any]]:
    rows = [row_out(r) for r in conn.execute(select(R).where(R.c.status == "new")).mappings()]
    rows.sort(key=lambda r: (not r["blocking"], -(r["score"] or 0.0), r["dedup_key"]))
    return rows


def record_feedback(conn: Connection, rec_id: uuid.UUID, status: str, note: str | None,
                    now: datetime) -> dict[str, Any]:
    """Aggiorna la card e crea la voce nel Journal (SQL sulla tabella decisions, nessun import)."""
    now = as_utc(now)
    r = conn.execute(select(R).where(R.c.id == rec_id)).mappings().first()
    if r is None:
        raise NotFound("Raccomandazione non trovata")
    if r["status"] != "new":
        raise Conflict("La raccomandazione ha già una risposta")
    conn.execute(update(R).where(R.c.id == rec_id).values(status=status, feedback_note=note, status_at=now))
    conn.execute(insert(get_table("decisions")).values(
        id=uuid.uuid4(), created_at=now, question=r["title"], chosen=CHOSEN[status], hypothesis=note,
        recommendation_id=rec_id))
    return row_out(conn.execute(select(R).where(R.c.id == rec_id)).mappings().first())


# ---- briefing ----
def _enabled(conn: Connection, module_id: str) -> bool:
    row = conn.execute(select(module_state.c.enabled).where(module_state.c.module_id == module_id)).first()
    return row is None or bool(row[0])


def plan_today(conn: Connection) -> dict[str, Any] | None:
    """Ultimo snapshot di dp_capacity_plan (M08), letto via SQL."""
    from brain.core.db import metadata
    t = metadata.tables.get("dp_capacity_plan")
    if t is None or not _enabled(conn, "M08_capacity"):
        return None
    run = latest_run_id(conn, "M08_capacity")
    if run is None:
        return None
    rows = conn.execute(select(t.c.plan_on, t.c.category_code, t.c.hours).where(t.c.run_id == run)).all()
    if not rows:
        return None
    hours = {r.category_code: float(r.hours or 0) for r in rows}
    return {"plan_on": rows[0].plan_on, "hours": hours, "total_h": round(sum(hours.values()), 2)}


def module_health(conn: Connection) -> list[dict[str, Any]]:
    return [{"module_id": r.module_id, "enabled": r.enabled, "health": r.health, "health_detail": r.health_detail,
             "disabled_reason": r.disabled_reason,
             "last_run_at": as_utc(r.last_run_at) if r.last_run_at else None}
            for r in conn.execute(select(module_state).order_by(module_state.c.module_id))]


def build_briefing(conn: Connection, cfg: RecommenderConfig, now: datetime) -> dict[str, Any]:
    rows = active_rows(conn)
    alerts = [r for r in rows if r["kind"] in cfg.alert_kinds]
    missing = [r for r in rows if r["kind"].endswith("_missing")]
    taken = {r["id"] for r in alerts} | {r["id"] for r in missing}
    actions = [r for r in rows if r["id"] not in taken]
    return {"generated_at": as_utc(now), "today": plan_today(conn), "actions": actions[: cfg.max_actions],
            "alerts": alerts, "missing": missing[: cfg.max_missing], "health": module_health(conn)}
__EOF__

w $M12/collect.py <<'__EOF__'
"""M12: raccolta dei candidati dai recommender dei moduli (meccanismo del registry) e card «dato mancante»."""
from __future__ import annotations

import logging
import uuid
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo

from sqlalchemy import Connection, Engine, select

from brain.common.types import Recommendation
from brain.core.config_plane import ConfigPlane
from brain.core.db import get_settings, metadata, module_state
from brain.core.registry import Registry
from brain.core.scheduler import RunContext
from brain.modules.m12_recommender.config_schema import RecommenderConfig

log = logging.getLogger("brain.m12")
MODULE_ID = "M12_recommender"
TEMPLATE_TIME_MISSING = "Non risultano ore registrate per ieri ({day})."
ACTION_TIME_MISSING = "Apri «Oggi» e inserisci le ore per categoria: bastano 30 secondi."
TEMPLATE_LESSONS_MISSING = "Nessuna lezione registrata negli ultimi {days} giorni."
ACTION_LESSONS_MISSING = "Importa il calendario (ICS) o inserisci le lezioni svolte."


def generic_missing(conn: Connection, registry: Registry, cfg: RecommenderConfig, now: datetime) -> list[Recommendation]:
    out: list[Recommendation] = []
    st = registry.status
    if st.get("M08_capacity") and st["M08_capacity"].enabled and "time_logs" in metadata.tables:
        yday = now.astimezone(ZoneInfo(get_settings().tz)).date() - timedelta(days=1)
        t = metadata.tables["time_logs"]
        if conn.execute(select(t.c.id).where(t.c.log_on == yday).limit(1)).first() is None:
            out.append(Recommendation(
                module_id=MODULE_ID, kind="time_log_missing", dedup_key="time_log_missing",
                title=TEMPLATE_TIME_MISSING.format(day=yday.strftime("%d/%m")), action=ACTION_TIME_MISSING,
                effort_hours=0.1, confidence="alta", evidence_type="regola", urgency_days=1))
    if st.get("M02_crm") and st["M02_crm"].enabled and "lessons" in metadata.tables:
        t = metadata.tables["lessons"]
        cutoff = now - timedelta(days=cfg.lessons_window_days)
        if conn.execute(select(t.c.id).where(t.c.starts_at >= cutoff, t.c.starts_at <= now).limit(1)).first() is None:
            out.append(Recommendation(
                module_id=MODULE_ID, kind="lessons_missing", dedup_key="lessons_missing",
                title=TEMPLATE_LESSONS_MISSING.format(days=cfg.lessons_window_days),
                action=ACTION_LESSONS_MISSING, effort_hours=0.1, confidence="alta", evidence_type="regola",
                urgency_days=3))
    return out


def collect_candidates(engine: Engine, registry: Registry, plane: ConfigPlane, now: datetime) -> list[Recommendation]:
    """Chiama recommend(ctx) dei moduli abilitati, con recommender dichiarati e non in errore."""
    cv = plane.config_version()
    out: list[Recommendation] = []
    with engine.connect() as conn:
        health = {r.module_id: r.health for r in conn.execute(select(module_state))}
    for mid in registry.order:
        st = registry.status.get(mid)
        if mid == MODULE_ID or st is None or not st.enabled or health.get(mid) == "errore":
            continue
        fn = registry.import_recommenders(mid)
        if fn is None:
            continue
        info = registry.modules[mid]
        cfg = plane.snapshot(mid) if info.manifest.config_schema else None
        try:
            recs = fn(RunContext(engine, cfg, uuid.uuid4(), cv, registry, plane))
        except Exception:  # un recommender rotto non deve fermare il briefing
            log.exception("recommender fallito: %s", mid)
            continue
        out += [r.model_copy(update={"config_version": cv, "module_version": info.manifest.version}) for r in recs]
    with engine.connect() as conn:
        out += generic_missing(conn, registry, plane.snapshot(MODULE_ID), now)
    return out
__EOF__

w $M12/router.py <<'__EOF__'
from __future__ import annotations

import uuid
from typing import Any, Literal

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel

from brain.common.timeutils import utc_now
from brain.modules.m12_recommender import collect, service

router = APIRouter(tags=["recommender"])


class FeedbackIn(BaseModel):
    status: Literal["accepted", "ignored", "disagreed"]
    note: str | None = None


@router.get("/briefing")
def get_briefing(request: Request) -> Any:
    """Ricalcola i candidati, aggiorna le card e restituisce il briefing."""
    st = request.app.state
    cfg = st.plane.snapshot(service.MODULE_ID)
    now = utc_now()
    candidates = collect.collect_candidates(st.engine, st.registry, st.plane, now)
    with st.engine.begin() as conn:
        service.store_candidates(conn, cfg, candidates, now, st.plane.config_version())
        return service.build_briefing(conn, cfg, now)


@router.get("/recommendations")
def get_recommendations(request: Request, status: str | None = None) -> Any:
    with request.app.state.engine.connect() as conn:
        return service.list_recommendations(conn, status)


@router.post("/recommendations/{rec_id}/feedback")
def post_feedback(rec_id: uuid.UUID, body: FeedbackIn, request: Request) -> Any:
    try:
        with request.app.state.engine.begin() as conn:
            return service.record_feedback(conn, rec_id, body.status, body.note, utc_now())
    except service.NotFound as e:
        raise HTTPException(404, str(e)) from e
    except service.Conflict as e:
        raise HTTPException(409, str(e)) from e
__EOF__

w $M12/module.py <<'__EOF__'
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
__EOF__

w $M12/tests/__init__.py <<'__EOF__'
"""Test di M12."""
__EOF__

w $M12/tests/test_recommender.py <<'__EOF__'
from __future__ import annotations

from datetime import datetime, timedelta, timezone
from typing import Any

import pytest

from brain.common.types import Estimate, Recommendation
from brain.core.db import metadata
from brain.modules.m12_recommender.config_schema import RecommenderConfig
from brain.modules.m12_recommender.service import (
    build_briefing, list_recommendations, rank, record_feedback, score, store_candidates,
)

pytestmark = pytest.mark.filterwarnings("ignore::sqlalchemy.exc.SAWarning")
NOW = datetime(2026, 12, 1, 8, 0, tzinfo=timezone.utc)
CFG = RecommenderConfig()
P = "/api/M12_recommender"


def R(key: str, *, ev: float | None = None, **kw: Any) -> Recommendation:
    base: dict[str, Any] = dict(module_id="MXX_fake", kind="fake", dedup_key=key, title=f"Titolo {key}",
                                action="Fai qualcosa", confidence="media", evidence_type="regola", effort_hours=1.0)
    if ev is not None:
        base["expected_value"] = Estimate(mean=ev, n=5, status="ok")
    return Recommendation(**(base | kw))


def refresh(db, cands: list[Recommendation], now: datetime = NOW) -> dict[str, Any]:
    with db.begin() as c:
        store_candidates(c, CFG, cands, now, 1)
        return build_briefing(c, CFG, now)


def keys(rows: list[dict[str, Any]]) -> list[str]:
    return [r["dedup_key"] for r in rows]


def test_a10_max_three_no_duplicates_blocking_first(db):
    cands = [R("A", ev=10), R("B", ev=5), R("C", ev=20), R("D", ev=2), R("A", ev=1),  # duplicato di A
             R("F", blocking=True), R("G", ev=1000, confidence="insufficiente")]
    b = refresh(db, cands)
    assert keys(b["actions"]) == ["F", "C", "A"]  # blocking in cima, poi per punteggio; max 3
    with db.connect() as c:
        stored = keys(list_recommendations(c, "new"))
    assert sorted(stored) == ["A", "B", "C", "D", "F"] and len(stored) == len(set(stored))


def test_score_rules():
    assert score(R("x", ev=10), CFG) == pytest.approx(8.0)            # 10/1 x 0,8
    assert score(R("x", ev=1, effort_hours=0.01), CFG) == pytest.approx(3.2)  # sforzo minimo 0,25
    assert score(R("x"), CFG) == pytest.approx(0.8)                   # senza VA: base_priority x w_conf
    assert score(R("x", confidence="alta", urgency_days=0), CFG) == pytest.approx(2.0)
    assert score(R("x", confidence="insufficiente"), CFG) is None
    order = [r.dedup_key for r, _ in rank([R("X", ev=0.5, confidence="alta"), R("Y")], CFG, NOW)]
    assert order == ["Y", "X"]  # 0,8 (base) contro 0,5


def test_expired_candidates_are_dropped(db):
    b = refresh(db, [R("old", expires_at=NOW - timedelta(hours=1)), R("ok")])
    assert keys(b["actions"]) == ["ok"]


def test_ignore_hides_for_14_days(db):
    b = refresh(db, [R("k")])
    rid = b["actions"][0]["id"]
    with db.begin() as c:
        record_feedback(c, rid, "ignored", None, NOW)
    for days, visible in ((1, False), (13, False), (15, True)):
        got = refresh(db, [R("k")], NOW + timedelta(days=days))
        assert (len(got["actions"]) == 1) is visible, days


def test_accepted_not_repeated_for_7_days(db):
    rid = refresh(db, [R("k")])["actions"][0]["id"]
    with db.begin() as c:
        record_feedback(c, rid, "accepted", "fatto", NOW)
    assert refresh(db, [R("k")], NOW + timedelta(days=6))["actions"] == []
    assert len(refresh(db, [R("k")], NOW + timedelta(days=8))["actions"]) == 1


def test_candidates_no_longer_proposed_expire(db):
    refresh(db, [R("a")])
    assert refresh(db, [], NOW + timedelta(hours=1))["actions"] == []
    with db.connect() as c:
        assert keys(list_recommendations(c, "expired")) == ["a"]


def test_feedback_creates_journal_entry_via_api(db, app_client):
    refresh(db, [R("k", title="Ricontatta P-AAAAAA")])
    rec = app_client.get(f"{P}/recommendations", params={"status": "new"}).json()[0]
    r = app_client.post(f"{P}/recommendations/{rec['id']}/feedback", json={"status": "accepted", "note": "ok"})
    assert r.status_code == 200 and r.json()["status"] == "accepted"
    entries = app_client.get("/api/M11_journal/decisions").json()
    assert len(entries) == 1 and entries[0]["question"] == "Ricontatta P-AAAAAA"
    assert entries[0]["chosen"] == "eseguita" and entries[0]["recommendation_id"] == rec["id"]
    assert app_client.post(f"{P}/recommendations/{rec['id']}/feedback", json={"status": "ignored"}).status_code == 409
    assert app_client.post(f"{P}/recommendations/{'0' * 8}-0000-0000-0000-{'0' * 12}/feedback",
                           json={"status": "ignored"}).status_code == 404


def test_briefing_endpoint_on_empty_data(app_client):
    b = app_client.get(f"{P}/briefing").json()
    assert set(b) == {"generated_at", "today", "actions", "alerts", "missing", "health"}
    assert len(b["actions"]) <= 3 and len(b["missing"]) == 2 and all(m["kind"].endswith("_missing") for m in b["missing"])
    assert b["today"] is None and any(h["module_id"] == "M12_recommender" for h in b["health"])
    again = app_client.get(f"{P}/briefing").json()  # idempotente: nessun duplicato
    assert [m["dedup_key"] for m in again["missing"]] == [m["dedup_key"] for m in b["missing"]]
    with_status = app_client.get(f"{P}/recommendations", params={"status": "new"}).json()
    assert len({r["dedup_key"] for r in with_status}) == len(with_status)


def test_run_job(app_client):
    r = app_client.post("/api/modules/M12_recommender/run")
    assert r.status_code == 200 and r.json()["status"] == "ok" and "stored" in r.json()["summary"], r.text
__EOF__

# ====================== migrazioni ======================
w backend/migrations/versions/m09_0001.py <<'__EOF__'
"""m09 fisco: dp_fiscal_projection

Revision ID: m09_0001
Revises: m08_0001
"""
import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql as pg

revision = "m09_0001"
down_revision = "m08_0001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "dp_fiscal_projection",
        sa.Column("run_id", pg.UUID(as_uuid=True), sa.ForeignKey("model_runs.id"), nullable=False),
        sa.Column("year", sa.Integer, nullable=False), sa.Column("collected_eur", sa.Numeric),
        sa.Column("projected_eur", pg.JSONB), sa.Column("reserve_eur", sa.Numeric),
        sa.Column("thresholds", pg.JSONB), sa.Column("status", sa.Text, nullable=False),
    )
    op.create_index("ix_dp_fiscal_projection_run_id", "dp_fiscal_projection", ["run_id"])
    op.execute(
        "CREATE VIEW dp_fiscal_projection_latest AS SELECT * FROM dp_fiscal_projection WHERE run_id = "
        "(SELECT id FROM model_runs WHERE module_id = 'M09_fiscal' AND status = 'ok' "
        "ORDER BY started_at DESC LIMIT 1)")


def downgrade() -> None:
    op.execute("DROP VIEW IF EXISTS dp_fiscal_projection_latest")
    op.drop_table("dp_fiscal_projection")
__EOF__

w backend/migrations/versions/m11_0001.py <<'__EOF__'
"""m11 journal: decisions

Revision ID: m11_0001
Revises: m09_0001
"""
import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql as pg

revision = "m11_0001"
down_revision = "m09_0001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "decisions",
        sa.Column("id", pg.UUID(as_uuid=True), primary_key=True, server_default=sa.text("gen_random_uuid()")),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.text("now()")),
        sa.Column("question", sa.Text, nullable=False), sa.Column("chosen", sa.Text, nullable=False),
        sa.Column("hypothesis", sa.Text), sa.Column("predicted_prob", sa.Numeric(3, 2)),
        sa.Column("horizon_on", sa.Date), sa.Column("outcome", sa.Boolean),
        sa.Column("resolved_at", sa.DateTime(timezone=True)),
        sa.Column("recommendation_id", pg.UUID(as_uuid=True)),
        sa.CheckConstraint("predicted_prob BETWEEN 0 AND 1", name="ck_decisions_prob"),
    )
    op.create_index("ix_decisions_created_at", "decisions", ["created_at"])


def downgrade() -> None:
    op.drop_table("decisions")
__EOF__

w backend/migrations/versions/m12_0001.py <<'__EOF__'
"""m12 recommender: recommendations

Revision ID: m12_0001
Revises: m11_0001
"""
import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql as pg

revision = "m12_0001"
down_revision = "m11_0001"
branch_labels = None
depends_on = None
TS = sa.DateTime(timezone=True)


def upgrade() -> None:
    op.create_table(
        "recommendations",
        sa.Column("id", pg.UUID(as_uuid=True), primary_key=True, server_default=sa.text("gen_random_uuid()")),
        sa.Column("module_id", sa.Text, nullable=False), sa.Column("kind", sa.Text, nullable=False),
        sa.Column("dedup_key", sa.Text, nullable=False),
        sa.Column("created_at", TS, nullable=False, server_default=sa.text("now()")), sa.Column("expires_at", TS),
        sa.Column("title", sa.Text, nullable=False), sa.Column("action", sa.Text, nullable=False),
        sa.Column("rationale", pg.JSONB, nullable=False), sa.Column("expected_value", pg.JSONB),
        sa.Column("effort_hours", sa.Numeric(4, 2), nullable=False, server_default=sa.text("0")),
        sa.Column("confidence", sa.Text, nullable=False), sa.Column("evidence_type", sa.Text, nullable=False),
        sa.Column("urgency_days", sa.Integer),
        sa.Column("reversible", sa.Boolean, nullable=False, server_default=sa.text("true")),
        sa.Column("blocking", sa.Boolean, nullable=False, server_default=sa.text("false")),
        sa.Column("status", sa.Text, nullable=False, server_default=sa.text("'new'")),
        sa.Column("status_at", TS), sa.Column("feedback_note", sa.Text), sa.Column("score", sa.Numeric),
        sa.Column("config_version", sa.Integer), sa.Column("module_version", sa.Text),
        sa.CheckConstraint("confidence IN ('alta','media','bassa','insufficiente')", name="ck_recs_confidence"),
        sa.CheckConstraint("evidence_type IN ('osservazionale','sperimentale','regola')", name="ck_recs_evidence"),
        sa.CheckConstraint("status IN ('new','accepted','ignored','disagreed','expired')", name="ck_recs_status"),
    )
    op.create_index("uq_recommendations_active_dedup", "recommendations", ["dedup_key"], unique=True,
                    postgresql_where=sa.text("status = 'new'"))
    op.create_index("ix_recommendations_status", "recommendations", ["status"])


def downgrade() -> None:
    op.drop_table("recommendations")
__EOF__

# ====================== test trasversali ======================
w backend/tests/test_real_modules_p4.py <<'__EOF__'
from fastapi.testclient import TestClient

from brain.main import DEFAULT_DIR, create_app

REAL = ["M02_crm", "M03_funnel", "M05_demand", "M08_capacity", "M09_fiscal", "M11_journal", "M12_recommender"]


def _client(engine) -> TestClient:
    return TestClient(create_app(engine=engine, modules_dir=DEFAULT_DIR, package="brain.modules",
                                 start_scheduler=False))


def _state(client: TestClient) -> tuple[dict, set]:
    data = client.get("/api/modules").json()
    return {m["id"]: m for m in data["modules"]}, {u["module_id"] for u in data["menu"]}


def test_a1_all_real_modules_load(engine):
    by_id, menu = _state(_client(engine))
    assert all(by_id[i]["enabled"] for i in REAL) and set(REAL) <= menu


def test_a1_disable_m02_cascades_to_m09(engine):
    c = _client(engine)
    impact = c.post("/api/modules/M02_crm/disable?dry_run=true").json()["impact"]
    assert "M09_fiscal" in impact and "M12_recommender" not in impact
    c.post("/api/modules/M02_crm/disable")
    by_id, menu = _state(c)
    assert not by_id["M09_fiscal"]["enabled"] and "M09_fiscal" not in menu
    assert by_id["M11_journal"]["enabled"] and by_id["M12_recommender"]["enabled"]
    assert c.get("/api/M09_fiscal/projection").status_code == 503


def test_a1_disable_m11_cascades_to_m12(engine):
    c = _client(engine)
    assert c.post("/api/modules/M11_journal/disable?dry_run=true").json()["impact"] == ["M12_recommender"]
    c.post("/api/modules/M11_journal/disable")
    by_id, menu = _state(c)
    assert not by_id["M11_journal"]["enabled"] and not by_id["M12_recommender"]["enabled"]
    assert not {"M11_journal", "M12_recommender"} & menu
    assert "M11_journal" in by_id["M12_recommender"]["disabled_reason"]
    assert by_id["M02_crm"]["enabled"] and by_id["M09_fiscal"]["enabled"]
__EOF__

# ====================== docs/DECISIONS.md ======================
if ! grep -q '^## Passo 4' docs/DECISIONS.md 2>/dev/null; then
cat >> docs/DECISIONS.md <<'__EOF__'

## Passo 4 (M09, M11, M12)

| # | Scelta | Alternative | Motivo |
|---|--------|-------------|--------|
| P4-1 | Le firme in `recommenders.py` non erano uniformi (`lead_stale(conn, cfg, now)`, `recommendations(plan, cfg)`): il meccanismo uniforme è `Module.recommend(ctx)`, già presente in M03 e M08. `Registry.import_recommenders(id)` restituisce `Module().recommend` per i moduli che dichiarano `recommenders` nel manifest. | Cambiare le firme | Diff più piccolo, nessuna modifica a M03/M08. |
| P4-2 | `RunContext` ha due campi opzionali, `registry` e `plane`, passati da `make_runner`: M12 ne ha bisogno per raccogliere i candidati. | Variabile globale | Nessuno stato globale (17.10). |
| P4-3 | I parametri `None` del Config Plane richiedono `JSONType` senza `none_as_null` (JSON `null` e non SQL NULL), altrimenti il seed viola il NOT NULL di `config_entries.value`. | Valore sentinella | Un parametro «non impostato» è `null`; widget `optional_number` per la UI. |
| P4-4 | M09: i vincoli di intervallo dei parametri opzionali stanno in `cross_validate` (non in `Param`), per non dipendere da `ge/le` su tipi `float \| None`. | `Param(min, max)` | Più sicuro con Pydantic. |
| P4-5 | M09: la soglia di riferimento per allerte e `blocking` è quella di permanenza. Si emette una sola allerta di livello (la più alta raggiunta) più `exit_reached` e `q90_over`. Blocking se livello ≥ 100%, soglia di uscita raggiunta o q90 > soglia. | Una card per livello | Meno rumore. |
| P4-6 | M09: finestra del bootstrap = `window_weeks` settimane complete prima di quella in corso, zeri inclusi; settimane restanti = giorni a fine anno / 7 (parte frazionaria pesata). Senza incassi nella finestra la proiezione è `insufficient`. Estimate: media, lo80 = q10, hi80 = q90, n = settimane con incassi. | Solo settimane non vuote | Non sovrastima gli incassi futuri. |
| P4-7 | M09: `status` del prodotto-dato = `insufficient` solo se mancano coefficiente o aliquote; la proiezione ha uno stato proprio. `GET /projection` calcola al momento, `GET /snapshot` legge l'ultimo run. | Un solo stato | Serve a mostrare la card «dato mancante». |
| P4-8 | M11: Brier con `min_decisions_for_brier` (default 1); le voci create dal feedback non hanno probabilità e restano fuori. `record_feedback_decision` esiste in M11, ma M12 inserisce in `decisions` via SQL (nessun import). | M12 chiama M11 via HTTP | Più semplice, stessa tabella. |
| P4-9 | M12: aggiunta la colonna `status_at` a `recommendations` (non in 17.5.1) per calcolare il periodo di silenzio. Indice univoco parziale su `dedup_key` per le card `new`. | Usare `decisions.created_at` | Più diretto e robusto. |
| P4-10 | M12: `GET /briefing` ricalcola i candidati e aggiorna le card (una sola card `new` per `dedup_key`); quelle non più proposte passano a `expired`. Il job delle 05:45 fa lo stesso. | Solo lettura dal job | Il briefing riflette i dati del momento. |
| P4-11 | M12: sono allarmi i tipi in `alert_kinds` (default `fiscal_alert`, `overload`), «dato mancante» i tipi che finiscono con `_missing`; tutto il resto sono azioni. Gli allarmi non contano nelle 3 azioni; una card `blocking` fra le azioni sta in cima. | Un solo elenco | Struttura del briefing in 11.5. |
| P4-12 | M12: le card eseguite non ricompaiono per `accepted_dedup_days` (7, regola di deduplicazione 11.3); rifiutate o ignorate per `cooldown_days` (14, visibili dal giorno 14). I candidati senza `dedup_key` univoco nella stessa raccolta: vince il più alto (blocking, punteggio). | Solo ignorate | Letterale 11.3 e 17.6. |
| P4-13 | M12: `time_log_missing` (nessuna ora registrata ieri) e `lessons_missing` (nessuna lezione, di qualunque stato, negli ultimi `lessons_window_days` = 14) con `dedup_key` fissa, così il silenzio dura 14 giorni. Richiedono M08 / M02 attivi. | Chiave con la data | Altrimenti il silenzio dura un giorno. |
| P4-14 | M12: `today` = ultimo snapshot di `dp_capacity_plan` (con `plan_on`, può essere di un giorno precedente); `None` se M08 è spento o non ha mai girato. | Calcolarlo al momento | M12 non importa codice di M08. |
| P4-15 | Un recommender che solleva un'eccezione viene saltato e registrato nel log; i moduli con `health = errore` non vengono interrogati. | Fermare il briefing | Degrado controllato (principio 6). |
__EOF__
echo "OK   docs/DECISIONS.md (aggiunta)"
else
  echo "SKIP docs/DECISIONS.md (sezione Passo 4 già presente)"
fi
# FINE SCRIPT