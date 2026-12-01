"""m08 tempo e capacità: day_logs, time_logs, dp_capacity_plan

Revision ID: m08_0001
Revises: m05_0001
"""
import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql as pg

revision = "m08_0001"
down_revision = "m05_0001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "day_logs",
        sa.Column("log_on", sa.Date, primary_key=True), sa.Column("energy", sa.SmallInteger),
        sa.Column("note", sa.Text),
        sa.CheckConstraint("energy BETWEEN 1 AND 5", name="ck_day_logs_energy"),
    )
    op.create_table(
        "time_logs",
        sa.Column("id", pg.UUID(as_uuid=True), primary_key=True, server_default=sa.text("gen_random_uuid()")),
        sa.Column("log_on", sa.Date, nullable=False), sa.Column("category_code", sa.Text, nullable=False),
        sa.Column("hours", sa.Numeric(4, 2), nullable=False),
        sa.Column("source", sa.Text, nullable=False, server_default=sa.text("'manual'")),
        sa.UniqueConstraint("log_on", "category_code", "source", name="uq_time_logs_day_cat_src"),
        sa.CheckConstraint("hours >= 0 AND hours <= 24", name="ck_time_logs_hours"),
        sa.CheckConstraint("source IN ('manual','calendar')", name="ck_time_logs_source"),
    )
    op.create_index("ix_time_logs_log_on", "time_logs", ["log_on"])
    op.create_table(
        "dp_capacity_plan",
        sa.Column("run_id", pg.UUID(as_uuid=True), sa.ForeignKey("model_runs.id"), nullable=False),
        sa.Column("plan_on", sa.Date, nullable=False), sa.Column("category_code", sa.Text, nullable=False),
        sa.Column("hours", sa.Numeric), sa.Column("note", sa.Text),
    )
    op.create_index("ix_dp_capacity_plan_run_id", "dp_capacity_plan", ["run_id"])
    op.execute(
        "CREATE VIEW dp_capacity_plan_latest AS SELECT * FROM dp_capacity_plan WHERE run_id = "
        "(SELECT id FROM model_runs WHERE module_id = 'M08_capacity' AND status = 'ok' "
        "ORDER BY started_at DESC LIMIT 1)")


def downgrade() -> None:
    op.execute("DROP VIEW IF EXISTS dp_capacity_plan_latest")
    for t in ("dp_capacity_plan", "time_logs", "day_logs"):
        op.drop_table(t)
