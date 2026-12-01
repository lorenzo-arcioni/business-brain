"""Logica di M02: lezioni, partecipanti, richieste e ore insegnate."""
from __future__ import annotations

import uuid
from collections import defaultdict
from datetime import date, datetime, timedelta
from decimal import Decimal
from typing import Any

from sqlalchemy import Connection, delete, insert, select, update

from brain.common.timeutils import as_utc, local_date, utc_now, week_start
from brain.modules.m02_crm import models as m
from brain.modules.m02_crm.service import (
    TO_COMPLETE, Conflict, Invalid, NotFound, check_code, dec, money, need, row_of,
)

OUTCOMES = ("attended", "no_show", "cancelled")


def _paying(charge_no_show: bool) -> set[str]:
    return {"attended", "no_show"} if charge_no_show else {"attended"}


def _parts_by_lesson(conn: Connection, ids: list[uuid.UUID]) -> dict[uuid.UUID, list[dict[str, Any]]]:
    out: dict[uuid.UUID, list[dict[str, Any]]] = defaultdict(list)
    if not ids:
        return out
    q = (select(m.lesson_participants, m.people.c.pseudonym)
         .join(m.people, m.people.c.id == m.lesson_participants.c.student_id)
         .where(m.lesson_participants.c.lesson_id.in_(ids)).order_by(m.people.c.pseudonym))
    for r in conn.execute(q).mappings():
        out[r["lesson_id"]].append(dict(r))
    return out


def lesson_out(r: dict[str, Any], parts: list[dict[str, Any]], charge_no_show: bool) -> dict[str, Any]:
    paying = _paying(charge_no_show)
    due = sum((dec(p["price_eur"]) for p in parts if p["status"] in paying), Decimal("0.00"))
    return {
        "id": r["id"], "starts_at": as_utc(r["starts_at"]), "duration_min": r["duration_min"],
        "hours": round(r["duration_min"] / 60, 2),  # ore insegnate: una volta per lezione
        "segment_code": r["segment_code"], "format_code": r["format_code"], "topic": r["topic"],
        "status": r["status"], "cancelled_by": r["cancelled_by"], "external_uid": r["external_uid"],
        "due_eur": float(due) if r["status"] == "done" else None,
        "incomplete": TO_COMPLETE in (r["segment_code"], r["format_code"]) or not parts,
        "participants": [{"student_id": p["student_id"], "pseudonym": p["pseudonym"],
                          "price_eur": float(dec(p["price_eur"])), "status": p["status"]} for p in parts],
    }


def get_lesson(conn: Connection, lesson_id: uuid.UUID, charge_no_show: bool = False) -> dict[str, Any]:
    r = row_of(conn, m.lessons, lesson_id)
    if r is None:
        raise NotFound("Lezione non trovata")
    return lesson_out(r, _parts_by_lesson(conn, [lesson_id])[lesson_id], charge_no_show)


def list_lessons(conn: Connection, *, date_from: date | None = None, date_to: date | None = None,
                 status: str | None = None, charge_no_show: bool = False) -> list[dict[str, Any]]:
    q = select(m.lessons).order_by(m.lessons.c.starts_at)
    if status:
        q = q.where(m.lessons.c.status == status)
    rows = [dict(r) for r in conn.execute(q).mappings()]
    rows = [r for r in rows if (date_from is None or local_date(r["starts_at"]) >= date_from)
            and (date_to is None or local_date(r["starts_at"]) <= date_to)]
    parts = _parts_by_lesson(conn, [r["id"] for r in rows])
    return [lesson_out(r, parts[r["id"]], charge_no_show) for r in rows]


def _add_participants(conn: Connection, lesson_id: uuid.UUID, participants: list[dict[str, Any]]) -> None:
    seen: set[uuid.UUID] = set()
    for p in participants:
        sid = p["student_id"]
        if sid in seen:
            raise Invalid("Partecipante duplicato")
        seen.add(sid)
        need(conn, m.students, sid, "Studente")
        price = dec(p["price_eur"])
        if price < 0:
            raise Invalid("Il prezzo non può essere negativo")
        conn.execute(insert(m.lesson_participants).values(lesson_id=lesson_id, student_id=sid,
                                                          price_eur=price, status="booked"))


def create_lesson(conn: Connection, *, starts_at: datetime, duration_min: int, segment_code: str,
                  format_code: str, topic: str | None = None, participants: list[dict[str, Any]] | None = None,
                  charge_no_show: bool = False) -> dict[str, Any]:
    if duration_min <= 0:
        raise Invalid("La durata deve essere positiva")
    check_code(conn, "segment", segment_code)
    check_code(conn, "lesson_format", format_code)
    lid = uuid.uuid4()
    conn.execute(insert(m.lessons).values(id=lid, starts_at=as_utc(starts_at), duration_min=duration_min,
                                          segment_code=segment_code, format_code=format_code, topic=topic,
                                          status="scheduled", created_at=utc_now()))
    _add_participants(conn, lid, participants or [])
    return get_lesson(conn, lid, charge_no_show)


def _scheduled(conn: Connection, lesson_id: uuid.UUID) -> dict[str, Any]:
    r = row_of(conn, m.lessons, lesson_id)
    if r is None:
        raise NotFound("Lezione non trovata")
    if r["status"] != "scheduled":
        raise Conflict("La lezione non è più programmata")
    return r


def update_lesson(conn: Connection, lesson_id: uuid.UUID, fields: dict[str, Any],
                  charge_no_show: bool = False) -> dict[str, Any]:
    cur = _scheduled(conn, lesson_id)
    if fields.get("segment_code") is not None:
        check_code(conn, "segment", fields["segment_code"], current=cur["segment_code"])
    if fields.get("format_code") is not None:
        check_code(conn, "lesson_format", fields["format_code"], current=cur["format_code"])
    vals = {k: v for k, v in fields.items() if k in ("segment_code", "format_code", "topic")}
    if vals:
        conn.execute(update(m.lessons).where(m.lessons.c.id == lesson_id).values(**vals))
    return get_lesson(conn, lesson_id, charge_no_show)


def set_participants(conn: Connection, lesson_id: uuid.UUID, participants: list[dict[str, Any]],
                     charge_no_show: bool = False) -> dict[str, Any]:
    _scheduled(conn, lesson_id)
    conn.execute(delete(m.lesson_participants).where(m.lesson_participants.c.lesson_id == lesson_id))
    _add_participants(conn, lesson_id, participants)
    return get_lesson(conn, lesson_id, charge_no_show)


def close_lesson(conn: Connection, lesson_id: uuid.UUID, outcomes: dict[uuid.UUID, str],
                 charge_no_show: bool = False) -> dict[str, Any]:
    _scheduled(conn, lesson_id)
    ids = {p["student_id"] for p in _parts_by_lesson(conn, [lesson_id])[lesson_id]}
    if not ids:
        raise Invalid("La lezione non ha partecipanti: aggiungili prima di chiuderla")
    if set(outcomes) != ids:
        raise Invalid("Serve l'esito di ogni partecipante, e solo dei partecipanti")
    if any(o not in OUTCOMES for o in outcomes.values()):
        raise Invalid("Esito non valido")
    if all(o == "cancelled" for o in outcomes.values()):
        raise Invalid("Tutti i partecipanti hanno annullato: usa «Annulla lezione»")
    for sid, outcome in outcomes.items():
        conn.execute(update(m.lesson_participants).where(
            m.lesson_participants.c.lesson_id == lesson_id, m.lesson_participants.c.student_id == sid
        ).values(status=outcome))
    conn.execute(update(m.lessons).where(m.lessons.c.id == lesson_id).values(status="done"))
    return get_lesson(conn, lesson_id, charge_no_show)


def cancel_lesson(conn: Connection, lesson_id: uuid.UUID, cancelled_by: str,
                  charge_no_show: bool = False) -> dict[str, Any]:
    _scheduled(conn, lesson_id)
    if cancelled_by not in ("student", "teacher"):
        raise Invalid("cancelled_by deve essere «student» o «teacher»")
    conn.execute(update(m.lesson_participants).where(m.lesson_participants.c.lesson_id == lesson_id)
                 .values(status="cancelled"))
    conn.execute(update(m.lessons).where(m.lessons.c.id == lesson_id)
                 .values(status="cancelled", cancelled_by=cancelled_by))
    return get_lesson(conn, lesson_id, charge_no_show)


def weekly_stats(conn: Connection, *, date_from: date | None = None, date_to: date | None = None,
                 charge_no_show: bool = False) -> list[dict[str, Any]]:
    """Ore insegnate (una volta per lezione) e dovuto per settimana (lunedì) e segmento."""
    rows = conn.execute(select(m.lessons).where(m.lessons.c.status == "done")).mappings().all()
    parts = _parts_by_lesson(conn, [r["id"] for r in rows])
    paying = _paying(charge_no_show)
    acc: dict[tuple[date, str], dict[str, Any]] = {}
    for r in rows:
        day = local_date(r["starts_at"])
        if (date_from and day < date_from) or (date_to and day > date_to):
            continue
        a = acc.setdefault((week_start(r["starts_at"]), r["segment_code"]),
                           {"minutes": 0, "due": Decimal("0.00"), "lessons": 0})
        a["minutes"] += r["duration_min"]
        a["due"] += sum((dec(p["price_eur"]) for p in parts[r["id"]] if p["status"] in paying), Decimal("0.00"))
        a["lessons"] += 1
    return [{"week_start": k[0], "segment_code": k[1], "hours": round(v["minutes"] / 60, 2),
             "due_eur": float(v["due"]), "lessons": v["lessons"]} for k, v in sorted(acc.items())]


# ---- richieste di lezione ----
def _request_out(r: dict[str, Any]) -> dict[str, Any]:
    return money(r, "requested_hours")


def create_request(conn: Connection, *, person_id: uuid.UUID, segment_code: str, requested_hours: Decimal,
                   requested_week: date, note: str | None = None,
                   created_at: datetime | None = None) -> dict[str, Any]:
    need(conn, m.people, person_id, "Persona")
    check_code(conn, "segment", segment_code)
    if dec(requested_hours) <= 0:
        raise Invalid("Le ore richieste devono essere positive")
    if requested_week.weekday() != 0:
        raise Invalid("La settimana richiesta deve essere indicata con il lunedì")
    rid = uuid.uuid4()
    conn.execute(insert(m.lesson_requests).values(
        id=rid, created_at=as_utc(created_at) if created_at else utc_now(), person_id=person_id,
        segment_code=segment_code, requested_hours=dec(requested_hours), requested_week=requested_week,
        outcome="open", note=note))
    return _request_out(need(conn, m.lesson_requests, rid, "Richiesta"))


def list_requests(conn: Connection, outcome: str | None = None) -> list[dict[str, Any]]:
    q = (select(m.lesson_requests, m.people.c.pseudonym)
         .join(m.people, m.people.c.id == m.lesson_requests.c.person_id)
         .order_by(m.lesson_requests.c.requested_week.desc(), m.lesson_requests.c.created_at.desc()))
    if outcome:
        q = q.where(m.lesson_requests.c.outcome == outcome)
    return [_request_out(dict(r)) for r in conn.execute(q).mappings()]


def resolve_request(conn: Connection, request_id: uuid.UUID, *, outcome: str,
                    decline_reason_code: str | None = None, lesson_id: uuid.UUID | None = None,
                    note: str | None = None) -> dict[str, Any]:
    cur = row_of(conn, m.lesson_requests, request_id)
    if cur is None:
        raise NotFound("Richiesta non trovata")
    if cur["outcome"] != "open":
        raise Conflict("La richiesta non è più aperta")
    vals: dict[str, Any] = {"outcome": outcome, "decline_reason_code": None, "lesson_id": None}
    if note is not None:
        vals["note"] = note
    if outcome == "accepted":
        if lesson_id is None:
            raise Invalid("Per accettare serve la lezione collegata")
        need(conn, m.lessons, lesson_id, "Lezione")
        vals["lesson_id"] = lesson_id
    elif outcome == "declined":
        if not decline_reason_code:
            raise Invalid("Il motivo del rifiuto è obbligatorio")
        check_code(conn, "decline_reason", decline_reason_code)
        vals["decline_reason_code"] = decline_reason_code
    elif outcome != "expired":
        raise Invalid("Esito non valido")
    conn.execute(update(m.lesson_requests).where(m.lesson_requests.c.id == request_id).values(**vals))
    return _request_out(need(conn, m.lesson_requests, request_id, "Richiesta"))


def expire_requests(conn: Connection, days: int, now: datetime | None = None) -> int:
    cutoff = (now or utc_now()) - timedelta(days=days)
    res = conn.execute(update(m.lesson_requests).where(
        m.lesson_requests.c.outcome == "open", m.lesson_requests.c.created_at < cutoff).values(outcome="expired"))
    return int(res.rowcount)
