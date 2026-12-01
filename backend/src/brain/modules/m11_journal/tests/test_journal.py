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
