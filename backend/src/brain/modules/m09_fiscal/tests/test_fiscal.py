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
