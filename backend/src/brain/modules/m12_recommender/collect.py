"""M12: raccolta dei candidati dai recommender dei moduli (meccanismo del registry) e card «dato mancante»."""
from __future__ import annotations

import logging
import uuid
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo

from sqlalchemy import Connection, Engine, select

from brain.common.types import Recommendation
from brain.core.config_plane import ConfigPlane
from brain.core.db import get_settings, metadata, module_state
from brain.core.registry import Registry
from brain.core.scheduler import RunContext
from brain.modules.m12_recommender.config_schema import RecommenderConfig

log = logging.getLogger("brain.m12")
MODULE_ID = "M12_recommender"
TEMPLATE_TIME_MISSING = "Non risultano ore registrate per ieri ({day})."
ACTION_TIME_MISSING = "Apri «Oggi» e inserisci le ore per categoria: bastano 30 secondi."
TEMPLATE_LESSONS_MISSING = "Nessuna lezione registrata negli ultimi {days} giorni."
ACTION_LESSONS_MISSING = "Importa il calendario (ICS) o inserisci le lezioni svolte."


def generic_missing(conn: Connection, registry: Registry, cfg: RecommenderConfig, now: datetime) -> list[Recommendation]:
    out: list[Recommendation] = []
    st = registry.status
    if st.get("M08_capacity") and st["M08_capacity"].enabled and "time_logs" in metadata.tables:
        yday = now.astimezone(ZoneInfo(get_settings().tz)).date() - timedelta(days=1)
        t = metadata.tables["time_logs"]
        if conn.execute(select(t.c.id).where(t.c.log_on == yday).limit(1)).first() is None:
            out.append(Recommendation(
                module_id=MODULE_ID, kind="time_log_missing", dedup_key="time_log_missing",
                title=TEMPLATE_TIME_MISSING.format(day=yday.strftime("%d/%m")), action=ACTION_TIME_MISSING,
                effort_hours=0.1, confidence="alta", evidence_type="regola", urgency_days=1))
    if st.get("M02_crm") and st["M02_crm"].enabled and "lessons" in metadata.tables:
        t = metadata.tables["lessons"]
        cutoff = now - timedelta(days=cfg.lessons_window_days)
        if conn.execute(select(t.c.id).where(t.c.starts_at >= cutoff, t.c.starts_at <= now).limit(1)).first() is None:
            out.append(Recommendation(
                module_id=MODULE_ID, kind="lessons_missing", dedup_key="lessons_missing",
                title=TEMPLATE_LESSONS_MISSING.format(days=cfg.lessons_window_days),
                action=ACTION_LESSONS_MISSING, effort_hours=0.1, confidence="alta", evidence_type="regola",
                urgency_days=3))
    return out


def collect_candidates(engine: Engine, registry: Registry, plane: ConfigPlane, now: datetime) -> list[Recommendation]:
    """Chiama recommend(ctx) dei moduli abilitati, con recommender dichiarati e non in errore."""
    cv = plane.config_version()
    out: list[Recommendation] = []
    with engine.connect() as conn:
        health = {r.module_id: r.health for r in conn.execute(select(module_state))}
    for mid in registry.order:
        st = registry.status.get(mid)
        if mid == MODULE_ID or st is None or not st.enabled or health.get(mid) == "errore":
            continue
        fn = registry.import_recommenders(mid)
        if fn is None:
            continue
        info = registry.modules[mid]
        cfg = plane.snapshot(mid) if info.manifest.config_schema else None
        try:
            recs = fn(RunContext(engine, cfg, uuid.uuid4(), cv, registry, plane))
        except Exception:  # un recommender rotto non deve fermare il briefing
            log.exception("recommender fallito: %s", mid)
            continue
        out += [r.model_copy(update={"config_version": cv, "module_version": info.manifest.version}) for r in recs]
    with engine.connect() as conn:
        out += generic_missing(conn, registry, plane.snapshot(MODULE_ID), now)
    return out
