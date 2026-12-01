"""m09 fisco: dp_fiscal_projection

Revision ID: m09_0001
Revises: m08_0001
"""
import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql as pg

revision = "m09_0001"
down_revision = "m08_0001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "dp_fiscal_projection",
        sa.Column("run_id", pg.UUID(as_uuid=True), sa.ForeignKey("model_runs.id"), nullable=False),
        sa.Column("year", sa.Integer, nullable=False), sa.Column("collected_eur", sa.Numeric),
        sa.Column("projected_eur", pg.JSONB), sa.Column("reserve_eur", sa.Numeric),
        sa.Column("thresholds", pg.JSONB), sa.Column("status", sa.Text, nullable=False),
    )
    op.create_index("ix_dp_fiscal_projection_run_id", "dp_fiscal_projection", ["run_id"])
    op.execute(
        "CREATE VIEW dp_fiscal_projection_latest AS SELECT * FROM dp_fiscal_projection WHERE run_id = "
        "(SELECT id FROM model_runs WHERE module_id = 'M09_fiscal' AND status = 'ok' "
        "ORDER BY started_at DESC LIMIT 1)")


def downgrade() -> None:
    op.execute("DROP VIEW IF EXISTS dp_fiscal_projection_latest")
    op.drop_table("dp_fiscal_projection")
