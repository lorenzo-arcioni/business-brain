"""Dati di prova. Da eseguire SOLO su un database di prova."""
import json
import os
import random
import urllib.request
import uuid
from datetime import date, datetime, timedelta, timezone

from sqlalchemy import insert, select, update

from brain.core.db import get_settings, make_engine
from brain.core.security import make_fernet
from brain.modules.m02_crm import models as m
from brain.modules.m02_crm import service as crm
from brain.modules.m08_capacity import service as cap
from brain.modules.m11_journal import service as jr

random.seed(42)
S = get_settings()
eng = make_engine(S.database_url)
f = make_fernet(S.fernet_key)
now = datetime.now(timezone.utc)
today = date.today()
monday = today - timedelta(days=today.weekday())
SEGS = ["univ_python", "sup_mat", "sup_info"]

with eng.begin() as c:
    if c.execute(select(m.people.c.id)).first():
        raise SystemExit("Il database contiene già persone: seed annullato.")
    crm.seed_taxonomies(c)
    students: list[tuple[uuid.UUID, str]] = []

    # --- lead: (fonte, segmento, n, p(prova), p(pagante|prova)) ---
    for src, seg, n, pt, pp in [("youtube", "univ_python", 30, 0.6, 0.5),
                                ("instagram", "sup_mat", 24, 0.5, 0.4),
                                ("superprof", "sup_info", 20, 0.55, 0.35)]:
        for i in range(n):
            age = random.randint(30, 120)
            t0 = now - timedelta(days=age)
            p = crm.create_person(c, f, name=f"Lead {src}-{i}")
            lead = crm.create_lead(c, person_id=p["id"], source_code=src, segment_code=seg)
            vals = {"created_at": t0, "last_contact_at": t0 + timedelta(days=1)}
            trial = random.random() < pt
            paying = trial and random.random() < pp
            if trial:
                vals["trial_at"] = t0 + timedelta(days=4)
            if paying:
                crm.lead_event(c, lead["id"], "convert", level="base")
                vals["converted_at"] = t0 + timedelta(days=8)
                students.append((p["id"], seg))
            elif random.random() < 0.6:
                vals.update(lost_at=t0 + timedelta(days=12), lost_reason_code=random.choice(["prezzo", "orario"]))
            c.execute(update(m.leads).where(m.leads.c.id == lead["id"]).values(**vals))

    # lead fermi (contattati da 8-12 giorni) e nuovi
    for i in range(4):
        p = crm.create_person(c, f, name=f"Fermo {i}")
        lead = crm.create_lead(c, person_id=p["id"], source_code="youtube", segment_code=random.choice(SEGS))
        d = random.randint(8, 12)
        c.execute(update(m.leads).where(m.leads.c.id == lead["id"]).values(
            created_at=now - timedelta(days=d + 2), last_contact_at=now - timedelta(days=d)))

    # studenti diretti: almeno 2 per segmento
    for seg in SEGS:
        for k in range(2):
            p = crm.create_person(c, f, name=f"Diretto {seg}-{k}")
            crm.create_student(c, person_id=p["id"], segment_code=seg, first_lesson_on=today - timedelta(days=90))
            students.append((p["id"], seg))

    # --- richieste (12 settimane) e lezioni passate ---
    by_seg = {s: [sid for sid, sg in students if sg == s] for s in SEGS}
    for w in range(12, 0, -1):
        wk = monday - timedelta(days=7 * w)
        for seg in SEGS:
            h = max(1, round(random.gauss(4 if seg == "univ_python" else 3, 1)))
            c.execute(insert(m.lesson_requests).values(
                id=uuid.uuid4(), created_at=now - timedelta(days=7 * w), person_id=random.choice(by_seg[seg]),
                segment_code=seg, requested_hours=h, requested_week=wk, outcome="accepted"))
            for _ in range(h):
                lid = uuid.uuid4()
                start = datetime.combine(wk + timedelta(days=random.randint(0, 4)), datetime.min.time(),
                                         tzinfo=timezone.utc).replace(hour=random.choice([14, 16, 18]))
                c.execute(insert(m.lessons).values(
                    id=lid, starts_at=start, duration_min=60, segment_code=seg, format_code="individuale",
                    topic="Demo", status="done", created_at=start))
                c.execute(insert(m.lesson_participants).values(
                    lesson_id=lid, student_id=random.choice(by_seg[seg]), price_eur=30, status="attended"))

    # lezioni di questa settimana (programmate)
    for dd in range(0, 5):
        seg = SEGS[dd % 3]
        lid = uuid.uuid4()
        start = datetime.combine(monday + timedelta(days=dd), datetime.min.time(), tzinfo=timezone.utc).replace(hour=15)
        c.execute(insert(m.lessons).values(
            id=lid, starts_at=start, duration_min=60, segment_code=seg, format_code="individuale",
            topic="Demo", status="scheduled", created_at=now))
        c.execute(insert(m.lesson_participants).values(
            lesson_id=lid, student_id=by_seg[seg][0], price_eur=30, status="booked"))

    # --- pagamenti (14 settimane) e fatture ---
    for i, (sid, _) in enumerate(students):
        for w in range(14):
            if random.random() < 0.7:
                crm.create_payment(c, student_id=sid, paid_on=monday - timedelta(days=7 * w + random.randint(0, 5)),
                                   amount_eur=random.choice([30, 45, 60, 90]), method="bonifico")
        if i % 3 == 0:
            crm.create_invoice(c, number=f"2026-{i + 1:03d}", issued_on=today - timedelta(days=5 * i),
                               total_eur=120, student_id=sid)

    # --- video ---
    for k, fmt in enumerate(["tutorial", "esame", "progetto", "teoria", "tutorial"]):
        crm.create_video(c, format_code=fmt, title=f"Video demo {k + 1}", published_on=today - timedelta(days=12 * k),
                         production_hours=random.choice([4, 6, 8]))

    # --- ore registrate (28 giorni) ---
    for d in range(1, 29):
        day = today - timedelta(days=d)
        if day.weekday() == 6:
            continue
        cap.save_quick(c, day, {"lesson_teach": random.choice([0, 2, 3]), "lesson_prep": 1, "admin_comms": 0.5,
                                "content_edit": random.choice([0, 1.5, 2])}, random.randint(2, 5), None)

    # --- decisioni, alcune chiuse ---
    for k, pr in enumerate([0.7, 0.6, 0.8, 0.5, 0.9, 0.3]):
        d = jr.create_decision(c, question=f"Decisione demo {k + 1}", chosen="sì", predicted_prob=pr,
                               horizon_on=today + timedelta(days=30))
        if k < 4:
            jr.resolve_decision(c, d["id"], outcome=random.random() < pr)

print("Dati inseriti. Ricalcolo i moduli...")
for mid in ["M03_funnel", "M05_demand", "M08_capacity", "M09_fiscal", "M11_journal", "M12_recommender"]:
    try:
        req = urllib.request.Request(f"http://localhost:8000/api/modules/{mid}/run", b"", method="POST")
        print(mid, json.loads(urllib.request.urlopen(req, timeout=60).read()))
    except Exception as e:  # noqa: BLE001
        print(mid, "FALLITO:", e)