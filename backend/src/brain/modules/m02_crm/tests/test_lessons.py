from __future__ import annotations

import pytest

from brain.modules.m02_crm.tests.conftest import P

pytestmark = pytest.mark.filterwarnings("ignore::sqlalchemy.exc.SAWarning")


def test_a3_group_lesson_hours_and_due(client, mk):
    ss = [mk.student() for _ in range(3)]
    lesson = mk.lesson([(ss[0], 20), (ss[1], 15), (ss[2], 15)], minutes=60)
    assert lesson["hours"] == 1.0 and lesson["due_eur"] is None
    r = client.post(f"{P}/lessons/{lesson['id']}/close", json={"outcomes": {s["id"]: "attended" for s in ss}})
    assert r.status_code == 200, r.text
    out = r.json()
    assert out["status"] == "done" and out["hours"] == 1.0 and out["due_eur"] == 50.0
    stats = client.get(f"{P}/stats/weekly").json()
    assert stats == [{"week_start": "2026-12-07", "segment_code": "univ_python", "hours": 1.0,
                      "due_eur": 50.0, "lessons": 1}]


def test_close_requires_every_outcome(client, mk):
    a, b = mk.student(), mk.student()
    lesson = mk.lesson([(a, 20), (b, 15)])
    url = f"{P}/lessons/{lesson['id']}/close"
    assert client.post(url, json={"outcomes": {a["id"]: "attended"}}).status_code == 422
    assert client.post(url, json={"outcomes": {a["id"]: "cancelled", b["id"]: "cancelled"}}).status_code == 422
    assert client.get(f"{P}/lessons").json()[0]["status"] == "scheduled"


def test_charge_no_show_config(client, mk):
    a, b = mk.student(), mk.student()
    lesson = mk.lesson([(a, 20), (b, 15)])
    client.post(f"{P}/lessons/{lesson['id']}/close", json={"outcomes": {a["id"]: "attended", b["id"]: "no_show"}})
    assert client.get(f"{P}/stats/weekly").json()[0]["due_eur"] == 20.0
    assert client.put("/api/config/M02_crm.charge_no_show", json={"value": True}).status_code == 200
    stats = client.get(f"{P}/stats/weekly").json()[0]
    assert stats["due_eur"] == 35.0 and stats["hours"] == 1.0


def test_cancel_and_duplicates(client, mk):
    a = mk.student()
    lesson = mk.lesson([(a, 20)])
    assert client.post(f"{P}/lessons/{lesson['id']}/cancel", json={"cancelled_by": "student"}).status_code == 200
    assert client.post(f"{P}/lessons/{lesson['id']}/cancel", json={"cancelled_by": "student"}).status_code == 409
    assert client.get(f"{P}/stats/weekly").json() == []
    dup = {"starts_at": "2026-12-08T10:00:00+01:00", "duration_min": 60, "segment_code": "univ_python",
           "format_code": "gruppo", "participants": [{"student_id": a["id"], "price_eur": 10}] * 2}
    assert client.post(f"{P}/lessons", json=dup).status_code == 422


def test_request_accepted_is_linked_to_lesson(client, mk):
    s = mk.student()
    lesson = mk.lesson([(s, 20)])
    body = {"person_id": s["id"], "segment_code": "univ_python", "requested_hours": 1.5, "requested_week": "2026-12-07"}
    rid = client.post(f"{P}/requests", json=body).json()["id"]
    assert client.post(f"{P}/requests/{rid}/resolve", json={"outcome": "accepted"}).status_code == 422
    ok = client.post(f"{P}/requests/{rid}/resolve", json={"outcome": "accepted", "lesson_id": lesson["id"]})
    assert ok.status_code == 200 and ok.json()["lesson_id"] == lesson["id"]
    assert client.post(f"{P}/requests/{rid}/resolve", json={"outcome": "expired"}).status_code == 409
