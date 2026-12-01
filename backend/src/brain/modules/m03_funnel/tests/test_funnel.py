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
