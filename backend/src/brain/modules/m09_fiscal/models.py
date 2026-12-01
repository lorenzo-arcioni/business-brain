from __future__ import annotations

from sqlalchemy import Column, ForeignKey, Integer, Table, Text, Uuid

from brain.common.dp import Num
from brain.core.db import JSONType, metadata

dp_fiscal_projection = Table(
    "dp_fiscal_projection", metadata,
    Column("run_id", Uuid, ForeignKey("model_runs.id"), nullable=False, index=True),
    Column("year", Integer, nullable=False), Column("collected_eur", Num),
    Column("projected_eur", JSONType), Column("reserve_eur", Num),
    Column("thresholds", JSONType), Column("status", Text, nullable=False),
)
