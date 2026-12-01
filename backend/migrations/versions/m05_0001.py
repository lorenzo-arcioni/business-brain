"""m05 domanda: dp_demand_forecast

Revision ID: m05_0001
Revises: m03_0001
"""
import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql as pg

revision = "m05_0001"
down_revision = "m03_0001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "dp_demand_forecast",
        sa.Column("run_id", pg.UUID(as_uuid=True), sa.ForeignKey("model_runs.id"), nullable=False),
        sa.Column("week_start", sa.Date, nullable=False), sa.Column("segment_code", sa.Text, nullable=False),
        sa.Column("q10", sa.Numeric), sa.Column("q50", sa.Numeric), sa.Column("q90", sa.Numeric),
        sa.Column("status", sa.Text, nullable=False),
        sa.CheckConstraint("extract(isodow from week_start) = 1", name="ck_dp_demand_monday"),
    )
    op.create_index("ix_dp_demand_forecast_run_id", "dp_demand_forecast", ["run_id"])
    op.execute(
        "CREATE VIEW dp_demand_forecast_latest AS SELECT * FROM dp_demand_forecast WHERE run_id = "
        "(SELECT id FROM model_runs WHERE module_id = 'M05_demand' AND status = 'ok' "
        "ORDER BY started_at DESC LIMIT 1)")


def downgrade() -> None:
    op.execute("DROP VIEW IF EXISTS dp_demand_forecast_latest")
    op.drop_table("dp_demand_forecast")
