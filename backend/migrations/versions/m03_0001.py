"""m03 funnel: dp_funnel_rates

Revision ID: m03_0001
Revises: m02_0001
"""
import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql as pg

revision = "m03_0001"
down_revision = "m02_0001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "dp_funnel_rates",
        sa.Column("run_id", pg.UUID(as_uuid=True), sa.ForeignKey("model_runs.id"), nullable=False),
        sa.Column("source_code", sa.Text, nullable=False), sa.Column("segment_code", sa.Text, nullable=False),
        sa.Column("stage", sa.Text, nullable=False),
        sa.Column("successes", sa.Integer, nullable=False), sa.Column("trials", sa.Integer, nullable=False),
        sa.Column("mean", sa.Numeric), sa.Column("lo80", sa.Numeric), sa.Column("hi80", sa.Numeric),
        sa.Column("status", sa.Text, nullable=False),
        sa.CheckConstraint("stage IN ('lead_to_trial','trial_to_paying')", name="ck_dp_funnel_stage"),
    )
    op.create_index("ix_dp_funnel_rates_run_id", "dp_funnel_rates", ["run_id"])
    op.execute(
        "CREATE VIEW dp_funnel_rates_latest AS SELECT * FROM dp_funnel_rates WHERE run_id = "
        "(SELECT id FROM model_runs WHERE module_id = 'M03_funnel' AND status = 'ok' "
        "ORDER BY started_at DESC LIMIT 1)")


def downgrade() -> None:
    op.execute("DROP VIEW IF EXISTS dp_funnel_rates_latest")
    op.drop_table("dp_funnel_rates")
