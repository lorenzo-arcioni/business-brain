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
