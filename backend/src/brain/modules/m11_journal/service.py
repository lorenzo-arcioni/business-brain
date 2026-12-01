"""M11: decisioni, chiusura con esito e punteggio di Brier."""
from __future__ import annotations

import uuid
from collections.abc import Sequence
from datetime import datetime
from typing import Any

from sqlalchemy import Connection, delete, insert, select, update

from brain.common.stats import insufficient
from brain.common.timeutils import as_utc, utc_now
from brain.common.types import Estimate
from brain.modules.m11_journal.models import decisions as D


class NotFound(Exception):
    pass


class Conflict(Exception):
    pass


def _out(r: Any) -> dict[str, Any]:
    d = dict(r)
    if d["predicted_prob"] is not None:
        d["predicted_prob"] = float(d["predicted_prob"])
    for k in ("created_at", "resolved_at"):
        if d[k] is not None:
            d[k] = as_utc(d[k])
    return d


def get_decision(conn: Connection, did: uuid.UUID) -> dict[str, Any]:
    r = conn.execute(select(D).where(D.c.id == did)).mappings().first()
    if r is None:
        raise NotFound("Decisione non trovata")
    return _out(r)


def list_decisions(conn: Connection, resolved: bool | None = None) -> list[dict[str, Any]]:
    q = select(D).order_by(D.c.created_at.desc())
    if resolved is True:
        q = q.where(D.c.resolved_at.is_not(None))
    elif resolved is False:
        q = q.where(D.c.resolved_at.is_(None))
    return [_out(r) for r in conn.execute(q).mappings()]


def create_decision(conn: Connection, *, question: str, chosen: str, hypothesis: str | None = None,
                    predicted_prob: float | None = None, horizon_on: Any = None,
                    recommendation_id: uuid.UUID | None = None, now: datetime | None = None) -> dict[str, Any]:
    did = uuid.uuid4()
    conn.execute(insert(D).values(
        id=did, created_at=now or utc_now(), question=question, chosen=chosen, hypothesis=hypothesis,
        predicted_prob=predicted_prob, horizon_on=horizon_on, recommendation_id=recommendation_id))
    return get_decision(conn, did)


def record_feedback_decision(conn: Connection, *, question: str, chosen: str, hypothesis: str | None,
                             recommendation_id: uuid.UUID, now: datetime | None = None) -> dict[str, Any]:
    """Voce del Journal per una risposta a una raccomandazione (senza probabilità né esito)."""
    return create_decision(conn, question=question, chosen=chosen, hypothesis=hypothesis,
                           recommendation_id=recommendation_id, now=now)


def update_decision(conn: Connection, did: uuid.UUID, fields: dict[str, Any]) -> dict[str, Any]:
    if get_decision(conn, did)["resolved_at"] is not None:
        raise Conflict("La decisione è già chiusa")
    if fields:
        conn.execute(update(D).where(D.c.id == did).values(**fields))
    return get_decision(conn, did)


def resolve_decision(conn: Connection, did: uuid.UUID, outcome: bool, now: datetime | None = None) -> dict[str, Any]:
    if get_decision(conn, did)["resolved_at"] is not None:
        raise Conflict("La decisione è già chiusa")
    conn.execute(update(D).where(D.c.id == did).values(outcome=outcome, resolved_at=now or utc_now()))
    return get_decision(conn, did)


def delete_decision(conn: Connection, did: uuid.UUID) -> None:
    get_decision(conn, did)
    conn.execute(delete(D).where(D.c.id == did))


def brier(pairs: Sequence[tuple[float, bool]]) -> float | None:
    """Media di (probabilità prevista - esito)^2; None senza coppie."""
    if not pairs:
        return None
    return sum((p - (1.0 if o else 0.0)) ** 2 for p, o in pairs) / len(pairs)


def calibration(conn: Connection, min_n: int = 1) -> dict[str, Any]:
    q = select(D.c.predicted_prob, D.c.outcome).where(D.c.outcome.is_not(None), D.c.predicted_prob.is_not(None))
    pairs = [(float(r.predicted_prob), bool(r.outcome)) for r in conn.execute(q)]
    b = brier(pairs)
    est = Estimate(mean=b, n=len(pairs), status="ok") if b is not None and len(pairs) >= min_n \
        else insufficient(len(pairs))
    return {"brier": est.model_dump(), "n": len(pairs)}
