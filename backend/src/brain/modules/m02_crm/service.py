"""Logica di M02: tassonomie, persone, lead, studenti, video, fatture e pagamenti."""
from __future__ import annotations

import re
import secrets
import uuid
from datetime import date
from decimal import Decimal
from typing import Any

from cryptography.fernet import Fernet
from sqlalchemy import Connection, Table, insert, select, update

from brain.common.timeutils import utc_now
from brain.core.db import taxonomies
from brain.core.security import decrypt, encrypt
from brain.modules.m02_crm import models as m

TO_COMPLETE = "da_definire"  # segnaposto per le lezioni importate da ICS
KINDS = ("segment", "lesson_format", "lead_source", "time_category", "video_format",
         "decline_reason", "lost_reason")
DEFAULTS: dict[str, list[tuple[str, str]]] = {
    "segment": [("univ_python", "Python (università)"), ("sup_info", "Informatica (superiori)"),
                ("sup_mat", "Matematica (superiori)")],
    "lesson_format": [("individuale", "Individuale"), ("gruppo", "Gruppo")],
    "lead_source": [("youtube", "YouTube"), ("instagram", "Instagram"), ("superprof", "Superprof"),
                    ("passaparola", "Passaparola"), ("altro", "Altro")],
    "time_category": [("lesson_teach", "Lezioni"), ("lesson_prep", "Preparazione lezioni"),
                      ("admin_comms", "Amministrazione e comunicazioni"), ("content_script", "Contenuti: sceneggiatura"),
                      ("content_record", "Contenuti: registrazione"), ("content_edit", "Contenuti: montaggio"),
                      ("content_promo", "Contenuti: promozione"), ("growth_other", "Crescita"),
                      ("brain_dev", "Sviluppo del sistema"), ("study_own", "Studio (magistrale)"),
                      ("rest", "Riposo")],
    "video_format": [("tutorial", "Tutorial"), ("esame", "Esame"), ("progetto", "Progetto"), ("teoria", "Teoria")],
    "decline_reason": [("capacita", "Capacità esaurita"), ("orario", "Orario"), ("prezzo", "Prezzo"),
                       ("argomento", "Argomento"), ("altro", "Altro")],
    "lost_reason": [("prezzo", "Prezzo"), ("nessuna_risposta", "Nessuna risposta"), ("orario", "Orario"),
                    ("argomento", "Argomento"), ("altro", "Altro")],
}


class CrmError(Exception):
    def __init__(self, message: str, detail: Any = None) -> None:
        super().__init__(message)
        self.detail = detail


class NotFound(CrmError):
    pass


class Conflict(CrmError):
    pass


class Invalid(CrmError):
    pass


# ---- utilità ----
def dec(x: Any) -> Decimal:
    return Decimal(str(x)).quantize(Decimal("0.01"))


def money(d: dict[str, Any], *keys: str) -> dict[str, Any]:
    for k in keys:
        if d.get(k) is not None:
            d[k] = float(dec(d[k]))
    return d


def row_of(conn: Connection, table: Table, key: uuid.UUID) -> dict[str, Any] | None:
    r = conn.execute(select(table).where(table.c.id == key)).mappings().first()
    return dict(r) if r else None


def need(conn: Connection, table: Table, key: uuid.UUID, label: str) -> dict[str, Any]:
    r = row_of(conn, table, key)
    if r is None:
        raise Invalid(f"{label} inesistente")
    return r


# ---- tassonomie ----
def seed_taxonomies(conn: Connection) -> int:
    have = {(r.kind, r.code) for r in conn.execute(select(taxonomies.c.kind, taxonomies.c.code))}
    rows = [dict(kind=k, code=c, label=lbl, sort=i, archived=False)
            for k, items in DEFAULTS.items() for i, (c, lbl) in enumerate(items) if (k, c) not in have]
    if rows:
        conn.execute(insert(taxonomies), rows)
    return len(rows)


def list_taxonomies(conn: Connection, kind: str | None = None, include_archived: bool = False) -> list[dict[str, Any]]:
    q = select(taxonomies).order_by(taxonomies.c.kind, taxonomies.c.sort, taxonomies.c.code)
    if kind:
        q = q.where(taxonomies.c.kind == kind)
    if not include_archived:
        q = q.where(taxonomies.c.archived.is_(False))
    return [dict(r) for r in conn.execute(q).mappings()]


def add_taxonomy(conn: Connection, kind: str, code: str, label: str, sort: int = 0) -> dict[str, Any]:
    if kind not in KINDS:
        raise Invalid(f"Tipo di tassonomia sconosciuto: {kind}")
    if not re.fullmatch(r"[a-z0-9_]{1,40}", code):
        raise Invalid("Il codice può contenere solo minuscole, cifre e «_» (max 40)")
    if not label.strip():
        raise Invalid("L'etichetta è obbligatoria")
    if conn.execute(select(taxonomies.c.code).where(taxonomies.c.kind == kind, taxonomies.c.code == code)).first():
        raise Conflict(f"Esiste già {kind}/{code}")
    conn.execute(insert(taxonomies).values(kind=kind, code=code, label=label.strip(), sort=sort, archived=False))
    return {"kind": kind, "code": code, "label": label.strip(), "sort": sort, "archived": False}


def set_archived(conn: Connection, kind: str, code: str, archived: bool) -> dict[str, Any]:
    res = conn.execute(update(taxonomies).where(taxonomies.c.kind == kind, taxonomies.c.code == code)
                       .values(archived=archived))
    if res.rowcount == 0:
        raise NotFound(f"Voce non trovata: {kind}/{code}")
    return {"kind": kind, "code": code, "archived": archived}


def check_code(conn: Connection, kind: str, code: str, current: str | None = None) -> None:
    """Il codice deve esistere; se archiviato è accettato solo se è già quello presente nei dati."""
    if code == TO_COMPLETE and current == TO_COMPLETE:
        return
    r = conn.execute(select(taxonomies.c.archived).where(taxonomies.c.kind == kind,
                                                         taxonomies.c.code == code)).first()
    if r is None:
        raise Invalid(f"Codice sconosciuto per «{kind}»: {code}")
    if r.archived and code != current:
        raise Invalid(f"Codice archiviato per «{kind}»: {code}")


# ---- persone ----
def _pseudonym(conn: Connection) -> str:
    for _ in range(50):
        p = "P-" + secrets.token_hex(3).upper()
        if conn.execute(select(m.people.c.id).where(m.people.c.pseudonym == p)).first() is None:
            return p
    raise CrmError("Impossibile generare uno pseudonimo univoco")


def person_out(r: dict[str, Any]) -> dict[str, Any]:
    out = {k: r[k] for k in ("id", "pseudonym", "is_minor", "guardian_consent", "created_at")}
    out["has_contacts"] = any(r[k] is not None for k in ("name_enc", "phone_enc", "email_enc"))
    return out


def create_person(conn: Connection, f: Fernet, *, name: str | None = None, phone: str | None = None,
                  email: str | None = None, is_minor: bool = False,
                  guardian_consent: bool = False) -> dict[str, Any]:
    pid = uuid.uuid4()
    conn.execute(insert(m.people).values(
        id=pid, pseudonym=_pseudonym(conn), name_enc=encrypt(f, name), phone_enc=encrypt(f, phone),
        email_enc=encrypt(f, email), is_minor=is_minor, guardian_consent=guardian_consent, created_at=utc_now()))
    return person_out(need(conn, m.people, pid, "Persona"))


def get_person(conn: Connection, pid: uuid.UUID) -> dict[str, Any]:
    r = row_of(conn, m.people, pid)
    if r is None:
        raise NotFound("Persona non trovata")
    return person_out(r)


def list_people(conn: Connection) -> list[dict[str, Any]]:
    return [person_out(dict(r)) for r in conn.execute(select(m.people).order_by(m.people.c.created_at)).mappings()]


def get_contacts(conn: Connection, f: Fernet, pid: uuid.UUID) -> dict[str, Any]:
    r = row_of(conn, m.people, pid)
    if r is None:
        raise NotFound("Persona non trovata")
    return {"id": r["id"], "pseudonym": r["pseudonym"], "name": decrypt(f, r["name_enc"]),
            "phone": decrypt(f, r["phone_enc"]), "email": decrypt(f, r["email_enc"])}


# ---- lead ----
def lead_status(r: dict[str, Any]) -> str:
    if r["lost_at"] is not None:
        return "perso"
    if r["converted_at"] is not None:
        return "pagante"
    if r["trial_at"] is not None:
        return "prova"
    return "contattato" if r["last_contact_at"] is not None else "nuovo"


def _leads_q() -> Any:
    return select(m.leads, m.people.c.pseudonym).join(m.people, m.people.c.id == m.leads.c.person_id)


def _lead_out(r: Any) -> dict[str, Any]:
    d = dict(r)
    d["status"] = lead_status(d)
    return d


def get_lead(conn: Connection, lead_id: uuid.UUID) -> dict[str, Any]:
    r = conn.execute(_leads_q().where(m.leads.c.id == lead_id)).mappings().first()
    if r is None:
        raise NotFound("Lead non trovato")
    return _lead_out(r)


def list_leads(conn: Connection, open_only: bool = False) -> list[dict[str, Any]]:
    q = _leads_q().order_by(m.leads.c.created_at.desc())
    if open_only:
        q = q.where(m.leads.c.lost_at.is_(None), m.leads.c.converted_at.is_(None))
    return [_lead_out(r) for r in conn.execute(q).mappings()]


def create_lead(conn: Connection, *, person_id: uuid.UUID, source_code: str, segment_code: str,
                video_id: uuid.UUID | None = None, utm_campaign: str | None = None,
                note: str | None = None) -> dict[str, Any]:
    need(conn, m.people, person_id, "Persona")
    check_code(conn, "lead_source", source_code)
    check_code(conn, "segment", segment_code)
    if video_id is not None:
        need(conn, m.videos, video_id, "Video")
    lid = uuid.uuid4()
    conn.execute(insert(m.leads).values(id=lid, person_id=person_id, created_at=utc_now(),
                                        source_code=source_code, segment_code=segment_code, video_id=video_id,
                                        utm_campaign=utm_campaign, note=note))
    return get_lead(conn, lid)


def lead_event(conn: Connection, lead_id: uuid.UUID, kind: str, *, reason_code: str | None = None,
               level: str | None = None) -> dict[str, Any]:
    lead = row_of(conn, m.leads, lead_id)
    if lead is None:
        raise NotFound("Lead non trovato")
    if lead["lost_at"] is not None:
        raise Conflict("Il lead è già perso")
    now = utc_now()
    if kind == "contact":
        vals: dict[str, Any] = {"last_contact_at": now}
    elif kind == "trial":
        vals = {"trial_at": now, "last_contact_at": now}
    elif kind == "convert":
        if lead["converted_at"] is not None:
            raise Conflict("Il lead è già convertito")
        vals = {"converted_at": now, "last_contact_at": now, "trial_at": lead["trial_at"] or now}
        if row_of(conn, m.students, lead["person_id"]) is None:
            conn.execute(insert(m.students).values(id=lead["person_id"], segment_code=lead["segment_code"],
                                                   level=level, active=True))
    elif kind == "lose":
        if not reason_code:
            raise Invalid("Il motivo della perdita è obbligatorio")
        check_code(conn, "lost_reason", reason_code)
        vals = {"lost_at": now, "lost_reason_code": reason_code}
    else:
        raise Invalid(f"Evento di lead sconosciuto: {kind}")
    conn.execute(update(m.leads).where(m.leads.c.id == lead_id).values(**vals))
    return get_lead(conn, lead_id)


# ---- studenti ----
def _students_q() -> Any:
    return select(m.students, m.people.c.pseudonym).join(m.people, m.people.c.id == m.students.c.id)


def get_student(conn: Connection, sid: uuid.UUID) -> dict[str, Any]:
    r = conn.execute(_students_q().where(m.students.c.id == sid)).mappings().first()
    if r is None:
        raise NotFound("Studente non trovato")
    return dict(r)


def list_students(conn: Connection, active_only: bool = False) -> list[dict[str, Any]]:
    q = _students_q().order_by(m.people.c.pseudonym)
    if active_only:
        q = q.where(m.students.c.active.is_(True))
    return [dict(r) for r in conn.execute(q).mappings()]


def create_student(conn: Connection, *, person_id: uuid.UUID, segment_code: str, level: str | None = None,
                   first_lesson_on: date | None = None) -> dict[str, Any]:
    need(conn, m.people, person_id, "Persona")
    if row_of(conn, m.students, person_id) is not None:
        raise Conflict("La persona è già uno studente")
    check_code(conn, "segment", segment_code)
    conn.execute(insert(m.students).values(id=person_id, segment_code=segment_code, level=level,
                                           first_lesson_on=first_lesson_on, active=True))
    return get_student(conn, person_id)


def update_student(conn: Connection, sid: uuid.UUID, fields: dict[str, Any]) -> dict[str, Any]:
    cur = get_student(conn, sid)
    if fields.get("segment_code") is not None:
        check_code(conn, "segment", fields["segment_code"], current=cur["segment_code"])
    vals = {k: v for k, v in fields.items() if k in ("segment_code", "level", "active", "end_reason", "ended_on")}
    if vals:
        conn.execute(update(m.students).where(m.students.c.id == sid).values(**vals))
    return get_student(conn, sid)


# ---- video ----
def create_video(conn: Connection, *, format_code: str, title: str, published_on: date,
                 production_hours: Decimal | None = None, url: str | None = None) -> dict[str, Any]:
    check_code(conn, "video_format", format_code)
    vid = uuid.uuid4()
    conn.execute(insert(m.videos).values(id=vid, format_code=format_code, title=title, published_on=published_on,
                                         production_hours=production_hours, url=url))
    return money(need(conn, m.videos, vid, "Video"), "production_hours")


def list_videos(conn: Connection) -> list[dict[str, Any]]:
    q = select(m.videos).order_by(m.videos.c.published_on.desc())
    return [money(dict(r), "production_hours") for r in conn.execute(q).mappings()]


# ---- fatture e pagamenti ----
def create_invoice(conn: Connection, *, number: str, issued_on: date, total_eur: Decimal,
                   student_id: uuid.UUID | None = None, note: str | None = None) -> dict[str, Any]:
    if student_id is not None:
        need(conn, m.students, student_id, "Studente")
    if conn.execute(select(m.invoices.c.id).where(m.invoices.c.number == number)).first():
        raise Conflict(f"Fattura già presente: {number}")
    iid = uuid.uuid4()
    conn.execute(insert(m.invoices).values(id=iid, number=number, issued_on=issued_on, student_id=student_id,
                                           total_eur=dec(total_eur), note=note))
    return money(need(conn, m.invoices, iid, "Fattura"), "total_eur")


def list_invoices(conn: Connection) -> list[dict[str, Any]]:
    q = select(m.invoices).order_by(m.invoices.c.issued_on.desc())
    return [money(dict(r), "total_eur") for r in conn.execute(q).mappings()]


def create_payment(conn: Connection, *, student_id: uuid.UUID, paid_on: date, amount_eur: Decimal,
                   method: str | None = None, invoice_id: uuid.UUID | None = None,
                   note: str | None = None) -> dict[str, Any]:
    need(conn, m.students, student_id, "Studente")
    if invoice_id is not None:
        need(conn, m.invoices, invoice_id, "Fattura")
    if dec(amount_eur) <= 0:
        raise Invalid("L'importo deve essere positivo")
    pid = uuid.uuid4()
    conn.execute(insert(m.payments).values(id=pid, student_id=student_id, paid_on=paid_on, amount_eur=dec(amount_eur),
                                           method=method, invoice_id=invoice_id, note=note))
    return money(need(conn, m.payments, pid, "Pagamento"), "amount_eur")


def list_payments(conn: Connection, year: int | None = None) -> list[dict[str, Any]]:
    q = (select(m.payments, m.people.c.pseudonym).join(m.people, m.people.c.id == m.payments.c.student_id)
         .order_by(m.payments.c.paid_on.desc()))
    if year is not None:
        q = q.where(m.payments.c.paid_on >= date(year, 1, 1), m.payments.c.paid_on <= date(year, 12, 31))
    return [money(dict(r), "amount_eur") for r in conn.execute(q).mappings()]
