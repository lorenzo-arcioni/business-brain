from __future__ import annotations

import uuid

from sqlalchemy import Boolean, CheckConstraint, Column, Index, Integer, Numeric, Table, Text, Uuid, text

from brain.common.dp import Num
from brain.common.timeutils import utc_now
from brain.core.db import TS, JSONType, metadata

recommendations = Table(
    "recommendations", metadata,
    Column("id", Uuid, primary_key=True, default=uuid.uuid4),
    Column("module_id", Text, nullable=False), Column("kind", Text, nullable=False),
    Column("dedup_key", Text, nullable=False),
    Column("created_at", TS, nullable=False, default=utc_now), Column("expires_at", TS),
    Column("title", Text, nullable=False), Column("action", Text, nullable=False),
    Column("rationale", JSONType, nullable=False), Column("expected_value", JSONType),
    Column("effort_hours", Numeric(4, 2, asdecimal=False), nullable=False, default=0),
    Column("confidence", Text, nullable=False), Column("evidence_type", Text, nullable=False),
    Column("urgency_days", Integer),
    Column("reversible", Boolean, nullable=False, default=True), Column("blocking", Boolean, nullable=False, default=False),
    Column("status", Text, nullable=False, default="new"),
    Column("status_at", TS),  # istante dell'ultima risposta (serve al periodo di silenzio)
    Column("feedback_note", Text), Column("score", Num),
    Column("config_version", Integer), Column("module_version", Text),
    CheckConstraint("confidence IN ('alta','media','bassa','insufficiente')", name="ck_recs_confidence"),
    CheckConstraint("evidence_type IN ('osservazionale','sperimentale','regola')", name="ck_recs_evidence"),
    CheckConstraint("status IN ('new','accepted','ignored','disagreed','expired')", name="ck_recs_status"),
    Index("uq_recommendations_active_dedup", "dedup_key", unique=True,
          postgresql_where=text("status = 'new'"), sqlite_where=text("status = 'new'")),
)
