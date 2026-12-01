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
