"""m11 journal: decisions

Revision ID: m11_0001
Revises: m09_0001
"""
import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql as pg

revision = "m11_0001"
down_revision = "m09_0001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "decisions",
        sa.Column("id", pg.UUID(as_uuid=True), primary_key=True, server_default=sa.text("gen_random_uuid()")),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.text("now()")),
        sa.Column("question", sa.Text, nullable=False), sa.Column("chosen", sa.Text, nullable=False),
        sa.Column("hypothesis", sa.Text), sa.Column("predicted_prob", sa.Numeric(3, 2)),
        sa.Column("horizon_on", sa.Date), sa.Column("outcome", sa.Boolean),
        sa.Column("resolved_at", sa.DateTime(timezone=True)),
        sa.Column("recommendation_id", pg.UUID(as_uuid=True)),
        sa.CheckConstraint("predicted_prob BETWEEN 0 AND 1", name="ck_decisions_prob"),
    )
    op.create_index("ix_decisions_created_at", "decisions", ["created_at"])


def downgrade() -> None:
    op.drop_table("decisions")
