from __future__ import annotations

import uuid
from datetime import date, timedelta
from decimal import Decimal
from types import SimpleNamespace

import pytest
from sqlalchemy import insert, text
from sqlalchemy.exc import IntegrityError

from brain.common.timeutils import utc_now
from brain.modules.m02_crm import lessons as les
from brain.modules.m02_crm import models as m
from brain.modules.m02_crm.module import Module
from brain.modules.m02_crm.tests.conftest import P

pytestmark = pytest.mark.filterwarnings("ignore::sqlalchemy.exc.SAWarning")

ICS = """BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//test//IT
BEGIN:VEVENT
UID:evt-1@test
DTSTART:20261207T090000Z
DTEND:20261207T100000Z
SUMMARY:Lezione Python
END:VEVENT
BEGIN:VEVENT
UID:evt-2@test
DTSTART:20261208T150000Z
DURATION:PT90M
END:VEVENT
BEGIN:VEVENT
UID:evt-3@test
DTSTART;VALUE=DATE:20261209
END:VEVENT
END:VCALENDAR
""".replace("\n", "\r\n")


def test_taxonomy_seed_and_validation(client, mk):
    tx = client.get(f"{P}/taxonomies").json()
    assert ("segment", "univ_python") in {(t["kind"], t["code"]) for t in tx}
    p = mk.person()
    lead = {"person_id": p["id"], "source_code": "tiktok", "segment_code": "univ_python"}
    assert client.post(f"{P}/leads", json=lead).status_code == 422
    new = {"kind": "lead_source", "code": "tiktok", "label": "TikTok"}
    assert client.post(f"{P}/taxonomies", json=new).status_code == 201
    assert client.post(f"{P}/leads", json=lead).status_code == 201
    assert client.post(f"{P}/taxonomies/lead_source/tiktok/archive").status_code == 200
    assert client.post(f"{P}/leads", json=lead).status_code == 422


def test_archived_code_stays_valid_in_existing_data(client, mk):
    s = mk.student("sup_mat")
    client.post(f"{P}/taxonomies/segment/sup_mat/archive")
    r = client.patch(f"{P}/students/{s['id']}", json={"level": "terza", "segment_code": "sup_mat"})
    assert r.status_code == 200 and r.json()["level"] == "terza"
    p = mk.person()
    assert client.post(f"{P}/students", json={"person_id": p["id"], "segment_code": "sup_mat"}).status_code == 422


def test_contacts_are_encrypted(client, engine, mk):
    p = mk.person("Mario Rossi")
    listing = client.get(f"{P}/people").text
    assert "Mario" not in listing and "m@example.it" not in listing
    with engine.connect() as c:
        row = c.execute(text("select name_enc, phone_enc, email_enc from people")).one()
    assert all(isinstance(b, bytes) and b.startswith(b"gAAAA") for b in row) and b"Mario" not in row[0]
    full = client.get(f"{P}/people/{p['id']}/contacts").json()
    assert full["name"] == "Mario Rossi" and full["email"] == "m@example.it"


def test_a4_declined_needs_reason(client, engine, mk):
    p = mk.person()
    body = {"person_id": p["id"], "segment_code": "univ_python", "requested_hours": 2, "requested_week": "2026-12-07"}
    rid = client.post(f"{P}/requests", json=body).json()["id"]
    url = f"{P}/requests/{rid}/resolve"
    assert client.post(url, json={"outcome": "declined"}).status_code == 422
    ok = client.post(url, json={"outcome": "declined", "decline_reason_code": "capacita"})
    assert ok.status_code == 200 and ok.json()["outcome"] == "declined"
    assert client.post(f"{P}/requests", json={**body, "requested_week": "2026-12-08"}).status_code == 422
    with pytest.raises(IntegrityError), engine.begin() as c:  # vincolo anche nel DB
        c.execute(insert(m.lesson_requests).values(
            person_id=uuid.UUID(p["id"]), segment_code="univ_python", requested_hours=1,
            requested_week=date(2026, 12, 7), outcome="declined"))


def test_expire_old_open_requests(client, engine, mk):
    p = mk.person()
    pid = uuid.UUID(p["id"])
    kw = dict(person_id=pid, segment_code="univ_python", requested_hours=Decimal("1"),
              requested_week=date(2026, 11, 2))
    with engine.begin() as c:
        old = les.create_request(c, created_at=utc_now() - timedelta(days=20), **kw)
        new = les.create_request(c, **kw)
    out = Module().run(SimpleNamespace(engine=engine, config=SimpleNamespace(request_expiry_days=14)))
    assert out["requests_expired"] == 1
    states = {r["id"]: r["outcome"] for r in client.get(f"{P}/requests").json()}
    assert states[str(old["id"])] == "expired" and states[str(new["id"])] == "open"


def test_a12_ics_import_is_idempotent(client):
    r1 = client.post(f"{P}/import/ics", json={"content": ICS}).json()
    assert r1 == {"created": 2, "existing": 0, "skipped": 1}
    r2 = client.post(f"{P}/import/ics", json={"content": ICS}).json()
    assert r2 == {"created": 0, "existing": 2, "skipped": 1}
    lessons = client.get(f"{P}/lessons").json()
    assert len(lessons) == 2 and all(x["incomplete"] for x in lessons)
    assert sorted(x["duration_min"] for x in lessons) == [60, 90]
    assert client.post(f"{P}/import/ics", json={"content": "non è un ics"}).status_code == 422


def test_csv_payments_import(client, mk):
    pseud = mk.student()["pseudonym"]
    csv_text = (f"Studente;Data;Importo;Metodo\n{pseud};07/12/2026;20,00;contanti\n"
                f"{pseud};08/12/2026;1.250,50;bonifico\n")
    body = {"content": csv_text, "mapping": {"student_pseudonym": "Studente", "paid_on": "Data",
                                              "amount": "Importo", "method": "Metodo"}}
    r1 = client.post(f"{P}/import/payments-csv", json=body).json()
    assert r1["imported"] == 2 and r1["duplicates"] == 0
    r2 = client.post(f"{P}/import/payments-csv", json=body).json()
    assert r2["imported"] == 0 and r2["duplicates"] == 2
    pays = client.get(f"{P}/payments", params={"year": 2026}).json()
    assert sorted(p["amount_eur"] for p in pays) == [20.0, 1250.5]
    bad = {**body, "content": "Studente;Data;Importo;Metodo\nP-ZZZZZZ;07/12/2026;5;x\n"}
    r = client.post(f"{P}/import/payments-csv", json=bad)
    assert r.status_code == 422 and r.json()["detail"]["errors"][0]["row"] == 2


def test_lead_flow(client, mk):
    p = mk.person()
    lead = client.post(f"{P}/leads", json={"person_id": p["id"], "source_code": "youtube",
                                           "segment_code": "univ_python"}).json()
    assert lead["status"] == "nuovo"

    def ev(kind: str, **kw: str):
        return client.post(f"{P}/leads/{lead['id']}/events", json={"kind": kind, **kw})

    assert ev("trial").json()["status"] == "prova"
    assert ev("lose").status_code == 422
    assert ev("convert", level="base").json()["status"] == "pagante"
    assert [s["id"] for s in client.get(f"{P}/students").json()] == [p["id"]]
