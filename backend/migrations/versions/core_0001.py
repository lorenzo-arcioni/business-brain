"""core tables

Revision ID: core_0001
Revises:
"""
import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql as pg

revision = "core_0001"
down_revision = None
branch_labels = None
depends_on = None

NOW = sa.text("now()")
UUID_DEFAULT = sa.text("gen_random_uuid()")


def upgrade() -> None:
    op.create_table(
        "taxonomies",
        sa.Column("kind", sa.Text, nullable=False),
        sa.Column("code", sa.Text, nullable=False),
        sa.Column("label", sa.Text, nullable=False),
        sa.Column("sort", sa.Integer, nullable=False, server_default=sa.text("0")),
        sa.Column("archived", sa.Boolean, nullable=False, server_default=sa.text("false")),
        sa.PrimaryKeyConstraint("kind", "code"),
    )
    op.create_table(
        "academic_calendar",
        sa.Column("id", pg.UUID(as_uuid=True), primary_key=True, server_default=UUID_DEFAULT),
        sa.Column("label", sa.Text, nullable=False),
        sa.Column("starts_on", sa.Date, nullable=False),
        sa.Column("ends_on", sa.Date, nullable=False),
        sa.Column("segment_code", sa.Text),
        sa.Column(
            "demand_multiplier", sa.Numeric(4, 2), nullable=False, server_default=sa.text("1.0")
        ),
        sa.CheckConstraint("demand_multiplier > 0", name="ck_academic_calendar_mult"),
    )
    op.create_table(
        "config_entries",
        sa.Column("key", sa.Text, primary_key=True),
        sa.Column("value", pg.JSONB, nullable=False),
        sa.Column("version", sa.Integer, nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False, server_default=NOW),
    )
    op.create_table(
        "config_history",
        sa.Column("id", sa.BigInteger, primary_key=True, autoincrement=True),
        sa.Column("key", sa.Text, nullable=False),
        sa.Column("old_value", pg.JSONB),
        sa.Column("new_value", pg.JSONB),
        sa.Column("config_version", sa.Integer, nullable=False),
        sa.Column("changed_at", sa.DateTime(timezone=True), nullable=False, server_default=NOW),
        sa.Column("reason", sa.Text),
    )
    op.create_index("ix_config_history_key", "config_history", ["key"])
    op.create_table(
        "module_state",
        sa.Column("module_id", sa.Text, primary_key=True),
        sa.Column("enabled", sa.Boolean, nullable=False, server_default=sa.text("true")),
        sa.Column("disabled_reason", sa.Text),
        sa.Column("last_run_at", sa.DateTime(timezone=True)),
        sa.Column("health", sa.Text, nullable=False, server_default=sa.text("'ok'")),
        sa.Column("health_detail", sa.Text),
    )
    op.create_table(
        "model_runs",
        sa.Column("id", pg.UUID(as_uuid=True), primary_key=True, server_default=UUID_DEFAULT),
        sa.Column("module_id", sa.Text, nullable=False),
        sa.Column("started_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("finished_at", sa.DateTime(timezone=True)),
        sa.Column("status", sa.Text, nullable=False),
        sa.Column("config_version", sa.Integer),
        sa.Column("module_version", sa.Text),
        sa.Column("summary", pg.JSONB),
    )
    op.create_table(
        "events",
        sa.Column("id", sa.BigInteger, primary_key=True, autoincrement=True),
        sa.Column("ts", sa.DateTime(timezone=True), nullable=False, server_default=NOW),
        sa.Column("type", sa.Text, nullable=False),
        sa.Column("payload", pg.JSONB),
        sa.Column("processed_at", sa.DateTime(timezone=True)),
    )


def downgrade() -> None:
    for t in (
        "events",
        "model_runs",
        "module_state",
        "config_history",
        "config_entries",
        "academic_calendar",
        "taxonomies",
    ):
        op.drop_table(t)