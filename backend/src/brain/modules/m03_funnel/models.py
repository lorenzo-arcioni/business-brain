from __future__ import annotations

from sqlalchemy import CheckConstraint, Column, ForeignKey, Integer, Table, Text, Uuid

from brain.common.dp import Num
from brain.core.db import metadata

dp_funnel_rates = Table(
    "dp_funnel_rates", metadata,
    Column("run_id", Uuid, ForeignKey("model_runs.id"), nullable=False, index=True),
    Column("source_code", Text, nullable=False), Column("segment_code", Text, nullable=False),
    Column("stage", Text, nullable=False),
    Column("successes", Integer, nullable=False), Column("trials", Integer, nullable=False),
    Column("mean", Num), Column("lo80", Num), Column("hi80", Num),
    Column("status", Text, nullable=False),
    CheckConstraint("stage IN ('lead_to_trial','trial_to_paying')", name="ck_dp_funnel_stage"),
)
