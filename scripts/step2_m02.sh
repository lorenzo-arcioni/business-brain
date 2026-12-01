#!/usr/bin/env bash
# Passo 2: modulo M02 CRM e Calendario. Eseguire dalla radice del repo.
set -euo pipefail

w() { mkdir -p "$(dirname "$1")"; if [ -e "$1" ] && [ "${FORCE:-0}" != 1 ]; then echo "SKIP $1"; cat >/dev/null; else cat >"$1"; echo "OK   $1"; fi; }

M=backend/src/brain/modules/m02_crm

w backend/src/brain/core/security.py <<'__EOF__'
from __future__ import annotations

from cryptography.fernet import Fernet, InvalidToken


class CryptoError(Exception):
    pass


def make_fernet(key: str) -> Fernet:
    if not key:
        raise CryptoError("FERNET_KEY non configurata")
    try:
        return Fernet(key.encode())
    except ValueError as e:
        raise CryptoError("FERNET_KEY non valida") from e


def encrypt(f: Fernet, value: str | None) -> bytes | None:
    if value is None or value == "":
        return None
    return f.encrypt(value.encode())


def decrypt(f: Fernet, token: bytes | None) -> str | None:
    if token is None:
        return None
    try:
        return f.decrypt(bytes(token)).decode()
    except InvalidToken as e:
        raise CryptoError("Dato non decifrabile con la chiave attuale") from e
__EOF__

w backend/src/brain/common/timeutils.py <<'__EOF__'
from __future__ import annotations

from datetime import date, datetime, timedelta, timezone
from zoneinfo import ZoneInfo

ROME = ZoneInfo("Europe/Rome")


def utc_now() -> datetime:
    return datetime.now(timezone.utc)


def as_utc(dt: datetime) -> datetime:
    """Un datetime naive (es. letto da SQLite) è considerato UTC."""
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def local_date(dt: datetime) -> date:
    return as_utc(dt).astimezone(ROME).date()


def monday_of(d: date) -> date:
    return d - timedelta(days=d.weekday())


def week_start(dt: datetime) -> date:
    return monday_of(local_date(dt))
__EOF__

w $M/__init__.py <<'__EOF__'
"""M02 CRM e Calendario."""
__EOF__

w $M/module.yaml <<'__EOF__'
id: M02_crm
name: CRM e Calendario
version: 0.1.0
layer: ingest
depends_on: []
optional_deps: []
consumes: []
provides: []
tables_owned: [people, students, videos, leads, invoices, payments, lessons, lesson_participants, lesson_requests]
schedule: daily 03:00
feature_flag: modules.M02_crm.enabled
degraded_mode: nessuna modalità degradata
recommenders: []
config_schema: config_schema.py
ui: {route: /studenti, label: Studenti e lezioni, order: 20}
__EOF__

w $M/config_schema.py <<'__EOF__'
from brain.core.config_plane import ModuleConfig, Param


class CrmConfig(ModuleConfig):
    charge_no_show: bool = Param(
        False, label="Addebita le lezioni a cui lo studente non si presenta", group="Lezioni",
        help="Se attivo, i no-show entrano nel dovuto della lezione.")
    request_expiry_days: int = Param(
        14, min=1, max=365, unit="giorni", label="Scadenza delle richieste aperte", group="Richieste",
        help="Le richieste ancora aperte dopo questo periodo passano a «scaduta».")
__EOF__

w $M/models.py <<'__EOF__'
from __future__ import annotations

import uuid
from typing import Any

from sqlalchemy import (
    Boolean, CheckConstraint, Column, Date, ForeignKey, Integer, LargeBinary, Numeric, Table, Text, Uuid,
)

from brain.common.timeutils import utc_now
from brain.core.db import TS, metadata

Money = Numeric(10, 2)


def _pk() -> Column[Any]:
    return Column("id", Uuid, primary_key=True, default=uuid.uuid4)


people = Table(
    "people", metadata, _pk(),
    Column("pseudonym", Text, nullable=False, unique=True),
    Column("name_enc", LargeBinary), Column("phone_enc", LargeBinary), Column("email_enc", LargeBinary),
    Column("is_minor", Boolean, nullable=False, default=False),
    Column("guardian_consent", Boolean, nullable=False, default=False),
    Column("created_at", TS, nullable=False, default=utc_now),
)

students = Table(
    "students", metadata,
    Column("id", Uuid, ForeignKey("people.id"), primary_key=True),
    Column("segment_code", Text, nullable=False), Column("level", Text),
    Column("first_lesson_on", Date), Column("active", Boolean, nullable=False, default=True),
    Column("end_reason", Text), Column("ended_on", Date),
)

videos = Table(
    "videos", metadata, _pk(),
    Column("format_code", Text, nullable=False), Column("title", Text, nullable=False),
    Column("published_on", Date, nullable=False), Column("production_hours", Numeric(5, 2)),
    Column("url", Text),
)

leads = Table(
    "leads", metadata, _pk(),
    Column("person_id", Uuid, ForeignKey("people.id"), nullable=False),
    Column("created_at", TS, nullable=False, default=utc_now),
    Column("source_code", Text, nullable=False), Column("segment_code", Text, nullable=False),
    Column("video_id", Uuid, ForeignKey("videos.id")), Column("utm_campaign", Text),
    Column("trial_at", TS), Column("converted_at", TS),
    Column("lost_at", TS), Column("lost_reason_code", Text),
    Column("last_contact_at", TS), Column("note", Text),
)

invoices = Table(
    "invoices", metadata, _pk(),
    Column("number", Text, nullable=False, unique=True), Column("issued_on", Date, nullable=False),
    Column("student_id", Uuid, ForeignKey("students.id")),
    Column("total_eur", Money, nullable=False), Column("note", Text),
    CheckConstraint("total_eur >= 0", name="ck_invoices_total"),
)

payments = Table(
    "payments", metadata, _pk(),
    Column("student_id", Uuid, ForeignKey("students.id"), nullable=False),
    Column("paid_on", Date, nullable=False), Column("amount_eur", Money, nullable=False),
    Column("method", Text), Column("invoice_id", Uuid, ForeignKey("invoices.id")), Column("note", Text),
    CheckConstraint("amount_eur > 0", name="ck_payments_amount"),
)

lessons = Table(
    "lessons", metadata, _pk(),
    Column("starts_at", TS, nullable=False), Column("duration_min", Integer, nullable=False),
    Column("segment_code", Text, nullable=False), Column("format_code", Text, nullable=False),
    Column("topic", Text), Column("status", Text, nullable=False, default="scheduled"),
    Column("cancelled_by", Text), Column("external_uid", Text, unique=True),
    Column("created_at", TS, nullable=False, default=utc_now),
    CheckConstraint("duration_min > 0", name="ck_lessons_duration"),
    CheckConstraint("status IN ('scheduled','done','cancelled')", name="ck_lessons_status"),
    CheckConstraint("cancelled_by IN ('student','teacher')", name="ck_lessons_cancelled_by"),
)

lesson_participants = Table(
    "lesson_participants", metadata,
    Column("lesson_id", Uuid, ForeignKey("lessons.id", ondelete="CASCADE"), primary_key=True),
    Column("student_id", Uuid, ForeignKey("students.id"), primary_key=True),
    Column("price_eur", Numeric(8, 2), nullable=False),
    Column("status", Text, nullable=False, default="booked"),
    Column("payment_id", Uuid, ForeignKey("payments.id")),
    CheckConstraint("price_eur >= 0", name="ck_participants_price"),
    CheckConstraint("status IN ('booked','attended','no_show','cancelled')", name="ck_participants_status"),
)

lesson_requests = Table(
    "lesson_requests", metadata, _pk(),
    Column("created_at", TS, nullable=False, default=utc_now),
    Column("person_id", Uuid, ForeignKey("people.id"), nullable=False),
    Column("segment_code", Text, nullable=False),
    Column("requested_hours", Numeric(4, 2), nullable=False),
    Column("requested_week", Date, nullable=False),
    Column("outcome", Text, nullable=False, default="open"),
    Column("decline_reason_code", Text),
    Column("lesson_id", Uuid, ForeignKey("lessons.id")), Column("note", Text),
    CheckConstraint("requested_hours > 0", name="ck_requests_hours"),
    CheckConstraint("outcome IN ('open','accepted','declined','expired')", name="ck_requests_outcome"),
    CheckConstraint("outcome <> 'declined' OR decline_reason_code IS NOT NULL", name="ck_requests_decline_reason"),
)
__EOF__

w backend/migrations/versions/m02_0001.py <<'__EOF__'
"""m02 crm tables

Revision ID: m02_0001
Revises: core_0001
"""
import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql as pg

revision = "m02_0001"
down_revision = "core_0001"
branch_labels = None
depends_on = None

NOW = sa.text("now()")
TS = sa.DateTime(timezone=True)


def _pk() -> sa.Column:
    return sa.Column("id", pg.UUID(as_uuid=True), primary_key=True, server_default=sa.text("gen_random_uuid()"))


def _uuid(name: str, ref: str | None = None, *, null: bool = True) -> sa.Column:
    args = [sa.ForeignKey(ref)] if ref else []
    return sa.Column(name, pg.UUID(as_uuid=True), *args, nullable=null)


def upgrade() -> None:
    op.create_table(
        "people", _pk(),
        sa.Column("pseudonym", sa.Text, nullable=False, unique=True),
        sa.Column("name_enc", sa.LargeBinary), sa.Column("phone_enc", sa.LargeBinary),
        sa.Column("email_enc", sa.LargeBinary),
        sa.Column("is_minor", sa.Boolean, nullable=False, server_default=sa.text("false")),
        sa.Column("guardian_consent", sa.Boolean, nullable=False, server_default=sa.text("false")),
        sa.Column("created_at", TS, nullable=False, server_default=NOW),
    )
    op.create_table(
        "students",
        sa.Column("id", pg.UUID(as_uuid=True), sa.ForeignKey("people.id"), primary_key=True),
        sa.Column("segment_code", sa.Text, nullable=False), sa.Column("level", sa.Text),
        sa.Column("first_lesson_on", sa.Date),
        sa.Column("active", sa.Boolean, nullable=False, server_default=sa.text("true")),
        sa.Column("end_reason", sa.Text), sa.Column("ended_on", sa.Date),
    )
    op.create_table(
        "videos", _pk(),
        sa.Column("format_code", sa.Text, nullable=False), sa.Column("title", sa.Text, nullable=False),
        sa.Column("published_on", sa.Date, nullable=False),
        sa.Column("production_hours", sa.Numeric(5, 2)), sa.Column("url", sa.Text),
    )
    op.create_table(
        "leads", _pk(), _uuid("person_id", "people.id", null=False),
        sa.Column("created_at", TS, nullable=False, server_default=NOW),
        sa.Column("source_code", sa.Text, nullable=False), sa.Column("segment_code", sa.Text, nullable=False),
        _uuid("video_id", "videos.id"), sa.Column("utm_campaign", sa.Text),
        sa.Column("trial_at", TS), sa.Column("converted_at", TS),
        sa.Column("lost_at", TS), sa.Column("lost_reason_code", sa.Text),
        sa.Column("last_contact_at", TS), sa.Column("note", sa.Text),
    )
    op.create_table(
        "invoices", _pk(),
        sa.Column("number", sa.Text, nullable=False, unique=True),
        sa.Column("issued_on", sa.Date, nullable=False), _uuid("student_id", "students.id"),
        sa.Column("total_eur", sa.Numeric(10, 2), nullable=False), sa.Column("note", sa.Text),
        sa.CheckConstraint("total_eur >= 0", name="ck_invoices_total"),
    )
    op.create_table(
        "payments", _pk(), _uuid("student_id", "students.id", null=False),
        sa.Column("paid_on", sa.Date, nullable=False),
        sa.Column("amount_eur", sa.Numeric(10, 2), nullable=False),
        sa.Column("method", sa.Text), _uuid("invoice_id", "invoices.id"), sa.Column("note", sa.Text),
        sa.CheckConstraint("amount_eur > 0", name="ck_payments_amount"),
    )
    op.create_index("ix_payments_paid_on", "payments", ["paid_on"])
    op.create_table(
        "lessons", _pk(),
        sa.Column("starts_at", TS, nullable=False), sa.Column("duration_min", sa.Integer, nullable=False),
        sa.Column("segment_code", sa.Text, nullable=False), sa.Column("format_code", sa.Text, nullable=False),
        sa.Column("topic", sa.Text),
        sa.Column("status", sa.Text, nullable=False, server_default=sa.text("'scheduled'")),
        sa.Column("cancelled_by", sa.Text), sa.Column("external_uid", sa.Text, unique=True),
        sa.Column("created_at", TS, nullable=False, server_default=NOW),
        sa.CheckConstraint("duration_min > 0", name="ck_lessons_duration"),
        sa.CheckConstraint("status IN ('scheduled','done','cancelled')", name="ck_lessons_status"),
        sa.CheckConstraint("cancelled_by IN ('student','teacher')", name="ck_lessons_cancelled_by"),
    )
    op.create_index("ix_lessons_starts_at", "lessons", ["starts_at"])
    op.create_table(
        "lesson_participants",
        sa.Column("lesson_id", pg.UUID(as_uuid=True), sa.ForeignKey("lessons.id", ondelete="CASCADE"),
                  primary_key=True),
        sa.Column("student_id", pg.UUID(as_uuid=True), sa.ForeignKey("students.id"), primary_key=True),
        sa.Column("price_eur", sa.Numeric(8, 2), nullable=False),
        sa.Column("status", sa.Text, nullable=False, server_default=sa.text("'booked'")),
        _uuid("payment_id", "payments.id"),
        sa.CheckConstraint("price_eur >= 0", name="ck_participants_price"),
        sa.CheckConstraint("status IN ('booked','attended','no_show','cancelled')", name="ck_participants_status"),
    )
    op.create_table(
        "lesson_requests", _pk(),
        sa.Column("created_at", TS, nullable=False, server_default=NOW),
        _uuid("person_id", "people.id", null=False), sa.Column("segment_code", sa.Text, nullable=False),
        sa.Column("requested_hours", sa.Numeric(4, 2), nullable=False),
        sa.Column("requested_week", sa.Date, nullable=False),
        sa.Column("outcome", sa.Text, nullable=False, server_default=sa.text("'open'")),
        sa.Column("decline_reason_code", sa.Text), _uuid("lesson_id", "lessons.id"), sa.Column("note", sa.Text),
        sa.CheckConstraint("requested_hours > 0", name="ck_requests_hours"),
        sa.CheckConstraint("extract(isodow from requested_week) = 1", name="ck_requests_monday"),
        sa.CheckConstraint("outcome IN ('open','accepted','declined','expired')", name="ck_requests_outcome"),
        sa.CheckConstraint("outcome <> 'declined' OR decline_reason_code IS NOT NULL",
                           name="ck_requests_decline_reason"),
    )


def downgrade() -> None:
    for t in ("lesson_requests", "lesson_participants", "lessons", "payments", "invoices",
              "leads", "videos", "students", "people"):
        op.drop_table(t)
__EOF__

w $M/schemas.py <<'__EOF__'
from __future__ import annotations

import uuid
from datetime import date, datetime
from decimal import Decimal
from typing import Literal

from pydantic import BaseModel, Field

Eur = Decimal


class TaxonomyIn(BaseModel):
    kind: str
    code: str
    label: str
    sort: int = 0


class PersonIn(BaseModel):
    name: str | None = None
    phone: str | None = None
    email: str | None = None
    is_minor: bool = False
    guardian_consent: bool = False


class LeadIn(BaseModel):
    person_id: uuid.UUID
    source_code: str
    segment_code: str
    video_id: uuid.UUID | None = None
    utm_campaign: str | None = None
    note: str | None = None


class LeadEventIn(BaseModel):
    kind: Literal["contact", "trial", "convert", "lose"]
    reason_code: str | None = None
    level: str | None = None


class StudentIn(BaseModel):
    person_id: uuid.UUID
    segment_code: str
    level: str | None = None
    first_lesson_on: date | None = None


class StudentPatch(BaseModel):
    segment_code: str | None = None
    level: str | None = None
    active: bool | None = None
    end_reason: str | None = None
    ended_on: date | None = None


class VideoIn(BaseModel):
    format_code: str
    title: str
    published_on: date
    production_hours: Decimal | None = Field(default=None, ge=0, max_digits=5, decimal_places=2)
    url: str | None = None


class ParticipantIn(BaseModel):
    student_id: uuid.UUID
    price_eur: Decimal = Field(ge=0, max_digits=8, decimal_places=2)


class ParticipantsIn(BaseModel):
    participants: list[ParticipantIn]


class LessonIn(BaseModel):
    starts_at: datetime
    duration_min: int = Field(gt=0, le=720)
    segment_code: str
    format_code: str
    topic: str | None = None
    participants: list[ParticipantIn] = []


class LessonPatch(BaseModel):
    segment_code: str | None = None
    format_code: str | None = None
    topic: str | None = None


class CloseIn(BaseModel):
    outcomes: dict[uuid.UUID, Literal["attended", "no_show", "cancelled"]]


class CancelIn(BaseModel):
    cancelled_by: Literal["student", "teacher"]


class RequestIn(BaseModel):
    person_id: uuid.UUID
    segment_code: str
    requested_hours: Decimal = Field(gt=0, max_digits=4, decimal_places=2)
    requested_week: date
    note: str | None = None


class ResolveIn(BaseModel):
    outcome: Literal["accepted", "declined", "expired"]
    decline_reason_code: str | None = None
    lesson_id: uuid.UUID | None = None
    note: str | None = None


class InvoiceIn(BaseModel):
    number: str
    issued_on: date
    total_eur: Decimal = Field(ge=0, max_digits=10, decimal_places=2)
    student_id: uuid.UUID | None = None
    note: str | None = None


class PaymentIn(BaseModel):
    student_id: uuid.UUID
    paid_on: date
    amount_eur: Decimal = Field(gt=0, max_digits=10, decimal_places=2)
    method: str | None = None
    invoice_id: uuid.UUID | None = None
    note: str | None = None


class IcsIn(BaseModel):
    content: str


class CsvIn(BaseModel):
    content: str
    mapping: dict[str, str]
    delimiter: str | None = Field(default=None, max_length=1)
    date_format: str | None = None
    dry_run: bool = False
__EOF__

w $M/service.py <<'__EOF__'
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
__EOF__

w $M/lessons.py <<'__EOF__'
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
__EOF__

w $M/imports.py <<'__EOF__'
"""Import di calendari ICS e di pagamenti CSV (contenuti passati come testo)."""
from __future__ import annotations

import csv
import io
import uuid
from collections import Counter
from datetime import date, datetime
from decimal import Decimal, InvalidOperation
from typing import Any

from icalendar import Calendar
from sqlalchemy import Connection, insert, select

from brain.common.timeutils import ROME, as_utc, utc_now
from brain.modules.m02_crm import models as m
from brain.modules.m02_crm.service import TO_COMPLETE, Invalid, dec

DATE_FORMATS = ("%Y-%m-%d", "%d/%m/%Y", "%d-%m-%Y", "%d.%m.%Y")
REQUIRED = ("student_pseudonym", "paid_on", "amount")


def parse_ics(text: str) -> tuple[list[dict[str, Any]], int]:
    """Ritorna (eventi importabili, ignorati). Ignora ricorrenze, giornate intere ed eventi senza UID."""
    try:
        cal = Calendar.from_ical(text)
    except ValueError as e:
        raise Invalid("File ICS non valido") from e
    events: list[dict[str, Any]] = []
    skipped = 0
    for ev in cal.walk("VEVENT"):
        uid = str(ev.get("UID", "")).strip()
        start = ev.decoded("DTSTART", None)
        if not uid or not isinstance(start, datetime) or "RRULE" in ev or "RECURRENCE-ID" in ev:
            skipped += 1
            continue
        if start.tzinfo is None:
            start = start.replace(tzinfo=ROME)
        end = ev.decoded("DTEND", None)
        duration = ev.decoded("DURATION", None)
        if isinstance(end, datetime):
            if end.tzinfo is None:
                end = end.replace(tzinfo=ROME)
            minutes = int((end - start).total_seconds() // 60)
        elif duration is not None:
            minutes = int(duration.total_seconds() // 60)
        else:
            minutes = 60
        if minutes <= 0:
            skipped += 1
            continue
        topic = str(ev.get("SUMMARY", "")).strip() or None
        events.append({"uid": uid, "starts_at": as_utc(start), "duration_min": minutes, "topic": topic})
    return events, skipped


def import_ics(conn: Connection, text: str) -> dict[str, int]:
    events, skipped = parse_ics(text)
    have = {r[0] for r in conn.execute(select(m.lessons.c.external_uid).where(m.lessons.c.external_uid.is_not(None)))}
    created = existing = 0
    for ev in events:
        if ev["uid"] in have:
            existing += 1
            continue
        have.add(ev["uid"])
        conn.execute(insert(m.lessons).values(
            id=uuid.uuid4(), starts_at=ev["starts_at"], duration_min=ev["duration_min"], segment_code=TO_COMPLETE,
            format_code=TO_COMPLETE, topic=ev["topic"], status="scheduled", external_uid=ev["uid"],
            created_at=utc_now()))
        created += 1
    return {"created": created, "existing": existing, "skipped": skipped}


def parse_amount(s: str) -> Decimal:
    t = s.strip().replace("€", "").replace(" ", "")
    if "," in t and "." in t:
        t = t.replace(".", "").replace(",", ".") if t.rfind(",") > t.rfind(".") else t.replace(",", "")
    elif "," in t:
        t = t.replace(",", ".")
    try:
        v = Decimal(t)
    except InvalidOperation as e:
        raise ValueError(f"importo non valido: {s!r}") from e
    if not v.is_finite() or v <= 0:
        raise ValueError(f"importo non positivo: {s!r}")
    return v.quantize(Decimal("0.01"))


def parse_date(s: str, fmt: str | None) -> date:
    for f in (fmt,) if fmt else DATE_FORMATS:
        try:
            return datetime.strptime(s.strip(), f).date()
        except ValueError:
            continue
    raise ValueError(f"data non valida: {s!r}")


def import_payments_csv(conn: Connection, text: str, mapping: dict[str, str], *, delimiter: str | None = None,
                        date_format: str | None = None, dry_run: bool = False) -> dict[str, Any]:
    """mapping: chiave interna -> nome colonna. Obbligatorie: student_pseudonym, paid_on, amount.
    Facoltative: method, note, invoice_number."""
    for k in REQUIRED:
        if not mapping.get(k):
            raise Invalid(f"Mappatura mancante: {k}")
    text = text.lstrip("\ufeff")
    first = text.splitlines()[0] if text.strip() else ""
    delim = delimiter or (";" if first.count(";") > first.count(",") else ",")
    reader = csv.DictReader(io.StringIO(text), delimiter=delim)
    cols = set(reader.fieldnames or [])
    bad = sorted({c for c in mapping.values() if c and c not in cols})
    if bad:
        raise Invalid("Colonne non trovate nel CSV: " + ", ".join(bad))
    pseudo = {r.pseudonym: r.id for r in conn.execute(
        select(m.people.c.pseudonym, m.students.c.id).select_from(m.people)
        .join(m.students, m.students.c.id == m.people.c.id))}
    invoices = {r.number: r.id for r in conn.execute(select(m.invoices.c.number, m.invoices.c.id))}

    def cell(raw: dict[str, Any], key: str) -> str:
        col = mapping.get(key)
        return (raw.get(col) or "").strip() if col else ""

    rows: list[dict[str, Any]] = []
    errors: list[dict[str, Any]] = []
    for n, raw in enumerate(reader, start=2):
        try:
            ps = cell(raw, "student_pseudonym")
            if ps not in pseudo:
                raise ValueError(f"studente sconosciuto: {ps!r}")
            inv = None
            if cell(raw, "invoice_number"):
                inv = invoices.get(cell(raw, "invoice_number"))
                if inv is None:
                    raise ValueError(f"fattura sconosciuta: {cell(raw, 'invoice_number')!r}")
            rows.append({"student_id": pseudo[ps], "paid_on": parse_date(cell(raw, "paid_on"), date_format),
                         "amount_eur": parse_amount(cell(raw, "amount")), "invoice_id": inv,
                         "method": cell(raw, "method") or None, "note": cell(raw, "note") or None})
        except ValueError as e:
            errors.append({"row": n, "error": str(e)})
    if errors and not dry_run:
        raise Invalid("CSV non importato: correggi le righe con errore", detail={
            "message": "CSV non importato: correggi le righe con errore", "errors": errors})
    have: Counter[tuple[Any, date, Decimal]] = Counter()
    sids = {r["student_id"] for r in rows}
    if sids:
        for r in conn.execute(select(m.payments.c.student_id, m.payments.c.paid_on, m.payments.c.amount_eur)
                              .where(m.payments.c.student_id.in_(sids))):
            have[(r.student_id, r.paid_on, dec(r.amount_eur))] += 1
    imported = duplicates = 0
    for r in rows:  # duplicato = stessa terna (studente, data, importo) già presente, contata come multiinsieme
        key = (r["student_id"], r["paid_on"], r["amount_eur"])
        if have[key] > 0:
            have[key] -= 1
            duplicates += 1
            continue
        imported += 1
        if not dry_run:
            conn.execute(insert(m.payments).values(id=uuid.uuid4(), **r))
    return {"imported": imported, "duplicates": duplicates, "errors": errors, "dry_run": dry_run}
__EOF__

w $M/router.py <<'__EOF__'
from __future__ import annotations

import uuid
from collections.abc import Callable
from datetime import date
from typing import Any

from cryptography.fernet import Fernet
from fastapi import APIRouter, Depends, HTTPException, Query, Request
from sqlalchemy import Connection

from brain.core.db import get_settings
from brain.core.security import CryptoError, make_fernet
from brain.modules.m02_crm import imports as imp
from brain.modules.m02_crm import lessons as les
from brain.modules.m02_crm import service as svc
from brain.modules.m02_crm.schemas import (
    CancelIn, CloseIn, CsvIn, IcsIn, InvoiceIn, LeadEventIn, LeadIn, LessonIn, LessonPatch, ParticipantsIn,
    PaymentIn, PersonIn, RequestIn, ResolveIn, StudentIn, StudentPatch, TaxonomyIn, VideoIn,
)

MODULE_ID = "M02_crm"


def _ensure_seed(request: Request) -> None:
    """Semina le tassonomie di default alla prima chiamata dopo l'avvio (idempotente)."""
    if getattr(request.app.state, "crm_seeded", False):
        return
    with request.app.state.engine.begin() as conn:
        svc.seed_taxonomies(conn)
    request.app.state.crm_seeded = True


router = APIRouter(tags=["crm"], dependencies=[Depends(_ensure_seed)])


def _call(request: Request, fn: Callable[[Connection], Any]) -> Any:
    try:
        with request.app.state.engine.begin() as conn:
            return fn(conn)
    except svc.NotFound as e:
        raise HTTPException(404, str(e)) from e
    except svc.Conflict as e:
        raise HTTPException(409, str(e)) from e
    except svc.Invalid as e:
        raise HTTPException(422, e.detail or str(e)) from e
    except CryptoError as e:
        raise HTTPException(500, str(e)) from e


def _fernet(request: Request) -> Fernet:
    f = getattr(request.app.state, "fernet", None)
    return f if f is not None else make_fernet(get_settings().fernet_key)


def _charge(request: Request) -> bool:
    return bool(request.app.state.plane.snapshot(MODULE_ID).charge_no_show)


# ---- tassonomie ----
@router.get("/taxonomies")
def get_taxonomies(request: Request, kind: str | None = None, include_archived: bool = False) -> Any:
    return _call(request, lambda c: svc.list_taxonomies(c, kind, include_archived))


@router.post("/taxonomies", status_code=201)
def post_taxonomy(body: TaxonomyIn, request: Request) -> Any:
    return _call(request, lambda c: svc.add_taxonomy(c, body.kind, body.code, body.label, body.sort))


@router.post("/taxonomies/{kind}/{code}/archive")
def archive_taxonomy(kind: str, code: str, request: Request) -> Any:
    return _call(request, lambda c: svc.set_archived(c, kind, code, True))


@router.post("/taxonomies/{kind}/{code}/restore")
def restore_taxonomy(kind: str, code: str, request: Request) -> Any:
    return _call(request, lambda c: svc.set_archived(c, kind, code, False))


# ---- persone e lead ----
@router.post("/people", status_code=201)
def post_person(body: PersonIn, request: Request) -> Any:
    return _call(request, lambda c: svc.create_person(c, _fernet(request), **body.model_dump()))


@router.get("/people")
def get_people(request: Request) -> Any:
    return _call(request, svc.list_people)


@router.get("/people/{person_id}/contacts")
def get_contacts(person_id: uuid.UUID, request: Request) -> Any:
    return _call(request, lambda c: svc.get_contacts(c, _fernet(request), person_id))


@router.post("/leads", status_code=201)
def post_lead(body: LeadIn, request: Request) -> Any:
    return _call(request, lambda c: svc.create_lead(c, **body.model_dump()))


@router.get("/leads")
def get_leads(request: Request, open_only: bool = False) -> Any:
    return _call(request, lambda c: svc.list_leads(c, open_only))


@router.post("/leads/{lead_id}/events")
def post_lead_event(lead_id: uuid.UUID, body: LeadEventIn, request: Request) -> Any:
    return _call(request, lambda c: svc.lead_event(c, lead_id, body.kind, reason_code=body.reason_code,
                                                   level=body.level))


# ---- studenti e video ----
@router.post("/students", status_code=201)
def post_student(body: StudentIn, request: Request) -> Any:
    return _call(request, lambda c: svc.create_student(c, **body.model_dump()))


@router.get("/students")
def get_students(request: Request, active_only: bool = False) -> Any:
    return _call(request, lambda c: svc.list_students(c, active_only))


@router.patch("/students/{student_id}")
def patch_student(student_id: uuid.UUID, body: StudentPatch, request: Request) -> Any:
    return _call(request, lambda c: svc.update_student(c, student_id, body.model_dump(exclude_unset=True)))


@router.post("/videos", status_code=201)
def post_video(body: VideoIn, request: Request) -> Any:
    return _call(request, lambda c: svc.create_video(c, **body.model_dump()))


@router.get("/videos")
def get_videos(request: Request) -> Any:
    return _call(request, svc.list_videos)


# ---- lezioni ----
@router.post("/lessons", status_code=201)
def post_lesson(body: LessonIn, request: Request) -> Any:
    charge = _charge(request)
    return _call(request, lambda c: les.create_lesson(c, charge_no_show=charge, **body.model_dump()))


@router.get("/lessons")
def get_lessons(request: Request, date_from: date | None = Query(None, alias="from"),
                date_to: date | None = Query(None, alias="to"), status: str | None = None) -> Any:
    charge = _charge(request)
    return _call(request, lambda c: les.list_lessons(c, date_from=date_from, date_to=date_to, status=status,
                                                     charge_no_show=charge))


@router.patch("/lessons/{lesson_id}")
def patch_lesson(lesson_id: uuid.UUID, body: LessonPatch, request: Request) -> Any:
    charge = _charge(request)
    return _call(request, lambda c: les.update_lesson(c, lesson_id, body.model_dump(exclude_unset=True), charge))


@router.put("/lessons/{lesson_id}/participants")
def put_participants(lesson_id: uuid.UUID, body: ParticipantsIn, request: Request) -> Any:
    charge = _charge(request)
    return _call(request, lambda c: les.set_participants(
        c, lesson_id, [p.model_dump() for p in body.participants], charge))


@router.post("/lessons/{lesson_id}/close")
def close_lesson(lesson_id: uuid.UUID, body: CloseIn, request: Request) -> Any:
    charge = _charge(request)
    return _call(request, lambda c: les.close_lesson(c, lesson_id, body.outcomes, charge))


@router.post("/lessons/{lesson_id}/cancel")
def cancel_lesson(lesson_id: uuid.UUID, body: CancelIn, request: Request) -> Any:
    charge = _charge(request)
    return _call(request, lambda c: les.cancel_lesson(c, lesson_id, body.cancelled_by, charge))


@router.get("/stats/weekly")
def get_weekly(request: Request, date_from: date | None = Query(None, alias="from"),
               date_to: date | None = Query(None, alias="to")) -> Any:
    charge = _charge(request)
    return _call(request, lambda c: les.weekly_stats(c, date_from=date_from, date_to=date_to,
                                                     charge_no_show=charge))


# ---- richieste ----
@router.post("/requests", status_code=201)
def post_request(body: RequestIn, request: Request) -> Any:
    return _call(request, lambda c: les.create_request(c, **body.model_dump()))


@router.get("/requests")
def get_requests(request: Request, outcome: str | None = None) -> Any:
    return _call(request, lambda c: les.list_requests(c, outcome))


@router.post("/requests/{request_id}/resolve")
def resolve_request(request_id: uuid.UUID, body: ResolveIn, request: Request) -> Any:
    return _call(request, lambda c: les.resolve_request(c, request_id, **body.model_dump()))


# ---- soldi ----
@router.post("/invoices", status_code=201)
def post_invoice(body: InvoiceIn, request: Request) -> Any:
    return _call(request, lambda c: svc.create_invoice(c, **body.model_dump()))


@router.get("/invoices")
def get_invoices(request: Request) -> Any:
    return _call(request, svc.list_invoices)


@router.post("/payments", status_code=201)
def post_payment(body: PaymentIn, request: Request) -> Any:
    return _call(request, lambda c: svc.create_payment(c, **body.model_dump()))


@router.get("/payments")
def get_payments(request: Request, year: int | None = None) -> Any:
    return _call(request, lambda c: svc.list_payments(c, year))


# ---- import ----
@router.post("/import/ics")
def import_ics(body: IcsIn, request: Request) -> Any:
    return _call(request, lambda c: imp.import_ics(c, body.content))


@router.post("/import/payments-csv")
def import_payments(body: CsvIn, request: Request) -> Any:
    return _call(request, lambda c: imp.import_payments_csv(
        c, body.content, body.mapping, delimiter=body.delimiter, date_format=body.date_format,
        dry_run=body.dry_run))
__EOF__

w $M/module.py <<'__EOF__'
from __future__ import annotations

from typing import Any

from brain.core.scheduler import RunContext
from brain.modules.m02_crm import lessons, service


class Module:
    """Job notturno: semina le tassonomie mancanti e fa scadere le richieste aperte troppo vecchie."""

    def run(self, ctx: RunContext) -> dict[str, Any]:
        days = int(getattr(ctx.config, "request_expiry_days", 14))
        with ctx.engine.begin() as conn:
            seeded = service.seed_taxonomies(conn)
            expired = lessons.expire_requests(conn, days)
        return {"taxonomies_seeded": seeded, "requests_expired": expired}
__EOF__

w $M/tests/__init__.py <<'__EOF__'
"""Test di M02."""
__EOF__

w $M/tests/conftest.py <<'__EOF__'
from __future__ import annotations

from typing import Any

import pytest
from cryptography.fernet import Fernet
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.pool import StaticPool

import brain.modules.m02_crm.models  # noqa: F401  (registra le tabelle prima di create_all)
from brain.core.db import metadata
from brain.main import DEFAULT_DIR, create_app

P = "/api/M02_crm"


@pytest.fixture
def engine():
    e = create_engine("sqlite://", poolclass=StaticPool, connect_args={"check_same_thread": False})
    metadata.create_all(e)
    yield e
    e.dispose()


@pytest.fixture
def client(engine):
    app = create_app(engine=engine, modules_dir=DEFAULT_DIR, package="brain.modules", start_scheduler=False)
    app.state.fernet = Fernet(Fernet.generate_key())
    return TestClient(app)


class Mk:
    def __init__(self, c: TestClient) -> None:
        self.c = c

    def person(self, name: str = "Mario Rossi", **kw: Any) -> dict[str, Any]:
        r = self.c.post(f"{P}/people", json={"name": name, "email": "m@example.it", "phone": "3331234567", **kw})
        assert r.status_code == 201, r.text
        return r.json()

    def student(self, segment: str = "univ_python") -> dict[str, Any]:
        p = self.person()
        r = self.c.post(f"{P}/students", json={"person_id": p["id"], "segment_code": segment})
        assert r.status_code == 201, r.text
        return r.json()

    def lesson(self, parts: list[tuple[dict[str, Any], float]], *, minutes: int = 60, fmt: str = "gruppo",
               segment: str = "univ_python", starts: str = "2026-12-07T10:00:00+01:00") -> dict[str, Any]:
        body = {"starts_at": starts, "duration_min": minutes, "segment_code": segment, "format_code": fmt,
                "participants": [{"student_id": s["id"], "price_eur": p} for s, p in parts]}
        r = self.c.post(f"{P}/lessons", json=body)
        assert r.status_code == 201, r.text
        return r.json()


@pytest.fixture
def mk(client):
    return Mk(client)
__EOF__

w $M/tests/test_lessons.py <<'__EOF__'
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
__EOF__

w $M/tests/test_crm.py <<'__EOF__'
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
__EOF__

# ---- docs/DECISIONS.md: aggiunta in coda (una sola volta) ----
if ! grep -q '^## M02 CRM' docs/DECISIONS.md 2>/dev/null; then
cat >> docs/DECISIONS.md <<'__EOF__'

## M02 CRM (passo 2)

| # | Scelta | Alternative | Motivo |
|---|--------|-------------|--------|
| M02-1 | Chiave Fernet da `app.state.fernet` se presente, altrimenti da `Settings.fernet_key`; senza chiave le API con contatti rispondono 500 con messaggio chiaro. | Cifrare nel DB | Semplice e testabile (17.2). |
| M02-2 | Pseudonimo `P-` + 6 caratteri esadecimali, univoco (vincolo e retry). | Contatore progressivo | Non rivela l'ordine di arrivo. |
| M02-3 | Seed delle tassonomie alla prima chiamata API dopo l'avvio e nel job notturno; inserisce solo le voci mancanti, non tocca etichette o archiviazioni. | Hook di avvio nel kernel | Non modifica `main.py`. |
| M02-4 | Un codice archiviato resta valido solo se è già quello presente nel dato che si aggiorna; per i nuovi dati è rifiutato. | Mai accettato | Segue 5.7, punto 9. |
| M02-5 | Le lezioni da ICS hanno segmento e formato `da_definire` (fuori tassonomia), `incomplete=true`; si completano con PATCH e PUT dei partecipanti. | Segmento nullo | Le colonne sono NOT NULL. |
| M02-6 | ICS: ricorrenze (RRULE, RECURRENCE-ID), giornate intere ed eventi senza UID sono ignorati e contati in `skipped`; ora senza fuso = Europe/Rome; senza DTEND/DURATION 60 min; eventi già presenti non aggiornati. | Espandere le ricorrenze | Più semplice. |
| M02-7 | CSV pagamenti: delimitatore automatico (`;` o `,`), studente per pseudonimo, tutto o niente con elenco errori (o `dry_run`). Doppioni = stessa terna (studente, data, importo), contata come multiinsieme. | Import parziale | Reimport sicuro senza perdere pagamenti uguali nello stesso giorno. |
| M02-8 | Importi in API come numeri JSON con 2 decimali; calcoli interni in `Decimal`. | Stringhe | Più comodo per il frontend. |
| M02-9 | «Chiudi lezione» richiede l'esito di tutti; se sono tutti `cancelled` si rifiuta (usare «Annulla lezione»). Le ore contano per ogni lezione `done`, anche se tutti no-show. | Contare solo con almeno un presente | Letterale 17.6. |
| M02-10 | Nessun vincolo sul numero di partecipanti per formato (individuale/gruppo). | Vincolo su `individuale` | Le tassonomie sono dinamiche. |
| M02-11 | Evento lead `convert`: crea lo studente (stesso id della persona) e imposta `trial_at` se mancante; `lose` richiede un motivo valido. | Conversione manuale | Coerenza del funnel. |
| M02-12 | Consenso del tutore per minorenni registrato ma non bloccante. | Bloccare | Verrà ripreso con la privacy. |
| M02-13 | Settimana = lunedì in Europe/Rome; datetime naive letti dal DB = UTC. | Fuso del server | Coerente con 17.2. |
| M02-14 | Eccezioni del service mappate in 404/409/422; una transazione per richiesta HTTP. | Handler globali | Non modifica `main.py`. |
| M02-15 | File extra nel modulo (`schemas.py`, `lessons.py`, `imports.py`) per restare sotto ~300 righe. | Un solo `service.py` | Vincolo di 17.1. |
| M02-16 | Nuovi `core/security.py` e `common/timeutils.py` (previsti da 17.4). | — | Condivisi dai passi successivi. |
| M02-17 | `depends_on` e `provides` vuoti (M00 non è un modulo registrato; gli altri moduli leggono le tabelle di M02). Codici dei formati video in minuscolo (`tutorial`, `esame`...). | `dp.lesson_history` | 17.4: i moduli comunicano via tabelle M02. |
| M02-18 | Test dentro il modulo con `conftest.py` e `engine` SQLite propri; il `TestClient` usa `create_app` con il modulo reale. | Fixture condivise | I conftest di `backend/tests` non valgono qui. |
__EOF__
echo "OK   docs/DECISIONS.md (aggiunta)"
else
  echo "SKIP docs/DECISIONS.md (sezione M02 già presente)"
fi
# FINE SCRIPT