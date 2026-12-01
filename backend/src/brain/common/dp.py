from __future__ import annotations

import uuid

from sqlalchemy import Connection, Numeric, Table, select

from brain.core.db import metadata, model_runs

Num = Numeric(asdecimal=False)  # numeri dei prodotti-dati: float in Python


def latest_run_id(conn: Connection, module_id: str) -> uuid.UUID | None:
    """Id dell'ultima esecuzione riuscita di un modulo."""
    r = conn.execute(
        select(model_runs.c.id)
        .where(model_runs.c.module_id == module_id, model_runs.c.status == "ok")
        .order_by(model_runs.c.started_at.desc()).limit(1)
    ).first()
    return None if r is None else uuid.UUID(str(r[0]))


def get_table(name: str) -> Table:
    """Tabella registrata sul metadata (sola lettura per i moduli che non la possiedono)."""
    t = metadata.tables.get(name)
    if t is None:
        raise LookupError(f"Tabella {name} non disponibile (modulo non caricato)")
    return t
