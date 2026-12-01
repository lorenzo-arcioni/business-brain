from __future__ import annotations

import uuid

from sqlalchemy import (
    CheckConstraint, Column, Date, ForeignKey, Numeric, SmallInteger, Table, Text, UniqueConstraint, Uuid,
)

from brain.common.dp import Num
from brain.core.db import metadata

day_logs = Table(
    "day_logs", metadata,
    Column("log_on", Date, primary_key=True), Column("energy", SmallInteger), Column("note", Text),
    CheckConstraint("energy BETWEEN 1 AND 5", name="ck_day_logs_energy"),
)

time_logs = Table(
    "time_logs", metadata,
    Column("id", Uuid, primary_key=True, default=uuid.uuid4),
    Column("log_on", Date, nullable=False), Column("category_code", Text, nullable=False),
    Column("hours", Numeric(4, 2, asdecimal=False), nullable=False),
    Column("source", Text, nullable=False, default="manual"),
    UniqueConstraint("log_on", "category_code", "source", name="uq_time_logs_day_cat_src"),
    CheckConstraint("hours >= 0 AND hours <= 24", name="ck_time_logs_hours"),
    CheckConstraint("source IN ('manual','calendar')", name="ck_time_logs_source"),
)

dp_capacity_plan = Table(
    "dp_capacity_plan", metadata,
    Column("run_id", Uuid, ForeignKey("model_runs.id"), nullable=False, index=True),
    Column("plan_on", Date, nullable=False), Column("category_code", Text, nullable=False),
    Column("hours", Num), Column("note", Text),
)
