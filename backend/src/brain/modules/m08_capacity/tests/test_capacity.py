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
    assert "overload" in p.alerts and p.content_h == 0 and p.fixed_h == pytest.approx(10.75)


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
