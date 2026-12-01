"""m12 recommender: recommendations

Revision ID: m12_0001
Revises: m11_0001
"""
import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql as pg

revision = "m12_0001"
down_revision = "m11_0001"
branch_labels = None
depends_on = None
TS = sa.DateTime(timezone=True)


def upgrade() -> None:
    op.create_table(
        "recommendations",
        sa.Column("id", pg.UUID(as_uuid=True), primary_key=True, server_default=sa.text("gen_random_uuid()")),
        sa.Column("module_id", sa.Text, nullable=False), sa.Column("kind", sa.Text, nullable=False),
        sa.Column("dedup_key", sa.Text, nullable=False),
        sa.Column("created_at", TS, nullable=False, server_default=sa.text("now()")), sa.Column("expires_at", TS),
        sa.Column("title", sa.Text, nullable=False), sa.Column("action", sa.Text, nullable=False),
        sa.Column("rationale", pg.JSONB, nullable=False), sa.Column("expected_value", pg.JSONB),
        sa.Column("effort_hours", sa.Numeric(4, 2), nullable=False, server_default=sa.text("0")),
        sa.Column("confidence", sa.Text, nullable=False), sa.Column("evidence_type", sa.Text, nullable=False),
        sa.Column("urgency_days", sa.Integer),
        sa.Column("reversible", sa.Boolean, nullable=False, server_default=sa.text("true")),
        sa.Column("blocking", sa.Boolean, nullable=False, server_default=sa.text("false")),
        sa.Column("status", sa.Text, nullable=False, server_default=sa.text("'new'")),
        sa.Column("status_at", TS), sa.Column("feedback_note", sa.Text), sa.Column("score", sa.Numeric),
        sa.Column("config_version", sa.Integer), sa.Column("module_version", sa.Text),
        sa.CheckConstraint("confidence IN ('alta','media','bassa','insufficiente')", name="ck_recs_confidence"),
        sa.CheckConstraint("evidence_type IN ('osservazionale','sperimentale','regola')", name="ck_recs_evidence"),
        sa.CheckConstraint("status IN ('new','accepted','ignored','disagreed','expired')", name="ck_recs_status"),
    )
    op.create_index("uq_recommendations_active_dedup", "recommendations", ["dedup_key"], unique=True,
                    postgresql_where=sa.text("status = 'new'"))
    op.create_index("ix_recommendations_status", "recommendations", ["status"])


def downgrade() -> None:
    op.drop_table("recommendations")
