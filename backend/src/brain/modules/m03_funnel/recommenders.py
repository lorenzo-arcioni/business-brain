from __future__ import annotations

from datetime import datetime

from sqlalchemy import Connection

from brain.common.types import Evidence, Recommendation
from brain.modules.m03_funnel.config_schema import FunnelConfig
from brain.modules.m03_funnel.service import MODULE_ID, stale_leads

TEMPLATE_LEAD_STALE = "Ricontatta {pseudonym}: nessun contatto da {days} giorni, lead da {source}."
ACTION_LEAD_STALE = "Scrivi o chiama oggi e registra il contatto."


def lead_stale(conn: Connection, cfg: FunnelConfig, now: datetime) -> list[Recommendation]:
    out: list[Recommendation] = []
    for s in stale_leads(conn, cfg, now):
        out.append(Recommendation(
            module_id=MODULE_ID, kind="lead_stale", dedup_key=f"lead_stale:{s['lead_id']}",
            title=TEMPLATE_LEAD_STALE.format(pseudonym=s["pseudonym"], days=s["days"], source=s["source_code"]),
            action=ACTION_LEAD_STALE,
            rationale=[Evidence(label="Giorni dall'ultimo contatto", value=str(s["days"])),
                       Evidence(label="Fonte", value=s["source_code"]),
                       Evidence(label="Segmento", value=s["segment_code"])],
            effort_hours=0.1, confidence="media", evidence_type="regola", urgency_days=1))
    return out
