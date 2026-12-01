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
