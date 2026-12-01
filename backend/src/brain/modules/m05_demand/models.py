from __future__ import annotations

from sqlalchemy import Column, Date, ForeignKey, Table, Text, Uuid

from brain.common.dp import Num
from brain.core.db import metadata

dp_demand_forecast = Table(
    "dp_demand_forecast", metadata,
    Column("run_id", Uuid, ForeignKey("model_runs.id"), nullable=False, index=True),
    Column("week_start", Date, nullable=False), Column("segment_code", Text, nullable=False),
    Column("q10", Num), Column("q50", Num), Column("q90", Num),
    Column("status", Text, nullable=False),  # ok | insufficient | fallback
)
