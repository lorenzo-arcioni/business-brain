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
