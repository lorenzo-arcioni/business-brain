from __future__ import annotations

from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict
from sqlalchemy import (
    JSON,
    BigInteger,
    Boolean,
    CheckConstraint,
    Column,
    Date,
    DateTime,
    Engine,
    Integer,
    MetaData,
    Numeric,
    Table,
    Text,
    Uuid,
    create_engine,
    text,
)
from sqlalchemy.dialects.postgresql import JSONB

import uuid


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    database_url: str = "postgresql+psycopg://brain:brain@localhost:5432/brain"
    fernet_key: str = ""
    tz: str = "Europe/Rome"
    static_dir: str = "/app/static"


@lru_cache
def get_settings() -> Settings:
    return Settings()


def make_engine(url: str) -> Engine:
    return create_engine(url, pool_pre_ping=True)


metadata = MetaData()
JSONType = JSON(none_as_null=True).with_variant(JSONB(none_as_null=True), "postgresql")
BigPk = BigInteger().with_variant(Integer(), "sqlite")
TS = DateTime(timezone=True)

taxonomies = Table(
    "taxonomies",
    metadata,
    Column("kind", Text, primary_key=True),
    Column("code", Text, primary_key=True),
    Column("label", Text, nullable=False),
    Column("sort", Integer, nullable=False, server_default=text("0")),
    Column("archived", Boolean, nullable=False, server_default=text("false")),
)

academic_calendar = Table(
    "academic_calendar",
    metadata,
    Column("id", Uuid, primary_key=True, default=uuid.uuid4),
    Column("label", Text, nullable=False),
    Column("starts_on", Date, nullable=False),
    Column("ends_on", Date, nullable=False),
    Column("segment_code", Text),
    Column("demand_multiplier", Numeric(4, 2), nullable=False, server_default=text("1.0")),
    CheckConstraint("demand_multiplier > 0", name="ck_academic_calendar_mult"),
)

config_entries = Table(
    "config_entries",
    metadata,
    Column("key", Text, primary_key=True),
    Column("value", JSONType, nullable=False),
    Column("version", Integer, nullable=False),
    Column("updated_at", TS, nullable=False),
)

config_history = Table(
    "config_history",
    metadata,
    Column("id", BigPk, primary_key=True, autoincrement=True),
    Column("key", Text, nullable=False, index=True),
    Column("old_value", JSONType),
    Column("new_value", JSONType),
    Column("config_version", Integer, nullable=False),
    Column("changed_at", TS, nullable=False),
    Column("reason", Text),
)

module_state = Table(
    "module_state",
    metadata,
    Column("module_id", Text, primary_key=True),
    Column("enabled", Boolean, nullable=False, server_default=text("true")),
    Column("disabled_reason", Text),
    Column("last_run_at", TS),
    Column("health", Text, nullable=False, server_default=text("'ok'")),
    Column("health_detail", Text),
)

model_runs = Table(
    "model_runs",
    metadata,
    Column("id", Uuid, primary_key=True, default=uuid.uuid4),
    Column("module_id", Text, nullable=False),
    Column("started_at", TS, nullable=False),
    Column("finished_at", TS),
    Column("status", Text, nullable=False),
    Column("config_version", Integer),
    Column("module_version", Text),
    Column("summary", JSONType),
)

events = Table(
    "events",
    metadata,
    Column("id", BigPk, primary_key=True, autoincrement=True),
    Column("ts", TS, nullable=False),
    Column("type", Text, nullable=False),
    Column("payload", JSONType),
    Column("processed_at", TS),
)