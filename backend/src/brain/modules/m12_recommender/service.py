"""M12: ranking, deduplica, persistenza, feedback e briefing. Legge altri moduli solo via SQL sul metadata."""
from __future__ import annotations

import uuid
from datetime import datetime, timedelta
from typing import Any

from sqlalchemy import Connection, insert, select, update

from brain.common.dp import get_table, latest_run_id
from brain.common.timeutils import as_utc
from brain.common.types import Recommendation
from brain.core.db import module_state
from brain.modules.m12_recommender.config_schema import RecommenderConfig
from brain.modules.m12_recommender.models import recommendations as R

MODULE_ID = "M12_recommender"
CHOSEN = {"accepted": "eseguita", "ignored": "ignorata", "disagreed": "non d'accordo"}


class NotFound(Exception):
    pass


class Conflict(Exception):
    pass


# ---- ranking ----
def score(rec: Recommendation, cfg: RecommenderConfig) -> float | None:
    """S = (VA / max(sforzo, 0,25)) x w_conf x w_urg; senza VA: priorità_base x w_conf x w_urg."""
    w_conf = {"alta": cfg.weight_high, "media": cfg.weight_medium, "bassa": cfg.weight_low}.get(rec.confidence)
    if w_conf is None:  # insufficiente: fuori dalla classifica
        return None
    w_urg = 1.0 if rec.urgency_days is None else 1 + 1 / (1 + max(rec.urgency_days, 0))
    ev = rec.expected_value
    if ev is not None and ev.mean is not None:
        return ev.mean / max(rec.effort_hours, 0.25) * w_conf * w_urg
    return cfg.base_priority * w_conf * w_urg


def rank(recs: list[Recommendation], cfg: RecommenderConfig, now: datetime) -> list[tuple[Recommendation, float]]:
    """Scarta scadute e insufficienti, tiene una sola card per dedup_key; blocking in cima, poi punteggio."""
    now = as_utc(now)
    best: dict[str, tuple[Recommendation, float]] = {}
    for r in recs:
        if r.expires_at is not None and as_utc(r.expires_at) <= now:
            continue
        s = score(r, cfg)
        if s is None:
            continue
        cur = best.get(r.dedup_key)
        if cur is None or (r.blocking, s) > (cur[0].blocking, cur[1]):
            best[r.dedup_key] = (r, s)
    return sorted(best.values(), key=lambda x: (not x[0].blocking, -x[1], x[0].dedup_key))


def suppressed_keys(conn: Connection, cfg: RecommenderConfig, now: datetime) -> set[str]:
    now = as_utc(now)
    cut_ignored = now - timedelta(days=cfg.cooldown_days)
    cut_accepted = now - timedelta(days=cfg.accepted_dedup_days)
    out: set[str] = set()
    q = select(R.c.dedup_key, R.c.status, R.c.status_at).where(
        R.c.status.in_(("ignored", "disagreed", "accepted")), R.c.status_at.is_not(None))
    for r in conn.execute(q):
        at = as_utc(r.status_at)
        if (r.status in ("ignored", "disagreed") and at > cut_ignored) or (r.status == "accepted" and at > cut_accepted):
            out.add(r.dedup_key)
    return out


# ---- persistenza ----
def _values(rec: Recommendation, s: float, config_version: int | None) -> dict[str, Any]:
    return {
        "module_id": rec.module_id, "kind": rec.kind, "dedup_key": rec.dedup_key, "expires_at": rec.expires_at,
        "title": rec.title, "action": rec.action, "rationale": [e.model_dump(mode="json") for e in rec.rationale],
        "expected_value": rec.expected_value.model_dump() if rec.expected_value else None,
        "effort_hours": rec.effort_hours, "confidence": rec.confidence, "evidence_type": rec.evidence_type,
        "urgency_days": rec.urgency_days, "reversible": rec.reversible, "blocking": rec.blocking,
        "score": s, "config_version": config_version, "module_version": rec.module_version,
    }


def store_candidates(conn: Connection, cfg: RecommenderConfig, recs: list[Recommendation], now: datetime,
                     config_version: int | None = None) -> int:
    """Upsert su dedup_key fra le card «new»; le card «new» non più proposte passano a «expired»."""
    now = as_utc(now)
    hidden = suppressed_keys(conn, cfg, now)
    ranked = [(r, s) for r, s in rank(recs, cfg, now) if r.dedup_key not in hidden]
    active = {r.dedup_key: r.id for r in conn.execute(select(R.c.id, R.c.dedup_key).where(R.c.status == "new"))}
    for rec, s in ranked:
        vals = _values(rec, s, config_version)
        if rec.dedup_key in active:
            conn.execute(update(R).where(R.c.id == active[rec.dedup_key]).values(**vals))
        else:
            conn.execute(insert(R).values(id=uuid.uuid4(), created_at=now, status="new", **vals))
    keep = {r.dedup_key for r, _ in ranked}
    for key, rid in active.items():
        if key not in keep:
            conn.execute(update(R).where(R.c.id == rid).values(status="expired", status_at=now))
    return len(ranked)


def row_out(r: Any) -> dict[str, Any]:
    d = dict(r)
    d["effort_hours"] = float(d["effort_hours"])
    d["score"] = None if d["score"] is None else float(d["score"])
    for k in ("created_at", "expires_at", "status_at"):
        if d[k] is not None:
            d[k] = as_utc(d[k])
    return d


def list_recommendations(conn: Connection, status: str | None = None) -> list[dict[str, Any]]:
    q = select(R).order_by(R.c.created_at.desc())
    if status:
        q = q.where(R.c.status == status)
    return [row_out(r) for r in conn.execute(q).mappings()]


def active_rows(conn: Connection) -> list[dict[str, Any]]:
    rows = [row_out(r) for r in conn.execute(select(R).where(R.c.status == "new")).mappings()]
    rows.sort(key=lambda r: (not r["blocking"], -(r["score"] or 0.0), r["dedup_key"]))
    return rows


def record_feedback(conn: Connection, rec_id: uuid.UUID, status: str, note: str | None,
                    now: datetime) -> dict[str, Any]:
    """Aggiorna la card e crea la voce nel Journal (SQL sulla tabella decisions, nessun import)."""
    now = as_utc(now)
    r = conn.execute(select(R).where(R.c.id == rec_id)).mappings().first()
    if r is None:
        raise NotFound("Raccomandazione non trovata")
    if r["status"] != "new":
        raise Conflict("La raccomandazione ha già una risposta")
    conn.execute(update(R).where(R.c.id == rec_id).values(status=status, feedback_note=note, status_at=now))
    conn.execute(insert(get_table("decisions")).values(
        id=uuid.uuid4(), created_at=now, question=r["title"], chosen=CHOSEN[status], hypothesis=note,
        recommendation_id=rec_id))
    return row_out(conn.execute(select(R).where(R.c.id == rec_id)).mappings().first())


# ---- briefing ----
def _enabled(conn: Connection, module_id: str) -> bool:
    row = conn.execute(select(module_state.c.enabled).where(module_state.c.module_id == module_id)).first()
    return row is None or bool(row[0])


def plan_today(conn: Connection) -> dict[str, Any] | None:
    """Ultimo snapshot di dp_capacity_plan (M08), letto via SQL."""
    from brain.core.db import metadata
    t = metadata.tables.get("dp_capacity_plan")
    if t is None or not _enabled(conn, "M08_capacity"):
        return None
    run = latest_run_id(conn, "M08_capacity")
    if run is None:
        return None
    rows = conn.execute(select(t.c.plan_on, t.c.category_code, t.c.hours).where(t.c.run_id == run)).all()
    if not rows:
        return None
    hours = {r.category_code: float(r.hours or 0) for r in rows}
    return {"plan_on": rows[0].plan_on, "hours": hours, "total_h": round(sum(hours.values()), 2)}


def module_health(conn: Connection) -> list[dict[str, Any]]:
    return [{"module_id": r.module_id, "enabled": r.enabled, "health": r.health, "health_detail": r.health_detail,
             "disabled_reason": r.disabled_reason,
             "last_run_at": as_utc(r.last_run_at) if r.last_run_at else None}
            for r in conn.execute(select(module_state).order_by(module_state.c.module_id))]


def build_briefing(conn: Connection, cfg: RecommenderConfig, now: datetime) -> dict[str, Any]:
    rows = active_rows(conn)
    alerts = [r for r in rows if r["kind"] in cfg.alert_kinds]
    missing = [r for r in rows if r["kind"].endswith("_missing")]
    taken = {r["id"] for r in alerts} | {r["id"] for r in missing}
    actions = [r for r in rows if r["id"] not in taken]
    return {"generated_at": as_utc(now), "today": plan_today(conn), "actions": actions[: cfg.max_actions],
            "alerts": alerts, "missing": missing[: cfg.max_missing], "health": module_health(conn)}
