from __future__ import annotations

import uuid

from sqlalchemy import Boolean, CheckConstraint, Column, Date, Numeric, Table, Text, Uuid

from brain.common.timeutils import utc_now
from brain.core.db import TS, metadata

decisions = Table(
    "decisions", metadata,
    Column("id", Uuid, primary_key=True, default=uuid.uuid4),
    Column("created_at", TS, nullable=False, default=utc_now),
    Column("question", Text, nullable=False), Column("chosen", Text, nullable=False),
    Column("hypothesis", Text), Column("predicted_prob", Numeric(3, 2, asdecimal=False)),
    Column("horizon_on", Date), Column("outcome", Boolean), Column("resolved_at", TS),
    Column("recommendation_id", Uuid),
    CheckConstraint("predicted_prob BETWEEN 0 AND 1", name="ck_decisions_prob"),
)
