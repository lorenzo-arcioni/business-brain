"""m02 crm tables

Revision ID: m02_0001
Revises: core_0001
"""
import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql as pg

revision = "m02_0001"
down_revision = "core_0001"
branch_labels = None
depends_on = None

NOW = sa.text("now()")
TS = sa.DateTime(timezone=True)


def _pk() -> sa.Column:
    return sa.Column("id", pg.UUID(as_uuid=True), primary_key=True, server_default=sa.text("gen_random_uuid()"))


def _uuid(name: str, ref: str | None = None, *, null: bool = True) -> sa.Column:
    args = [sa.ForeignKey(ref)] if ref else []
    return sa.Column(name, pg.UUID(as_uuid=True), *args, nullable=null)


def upgrade() -> None:
    op.create_table(
        "people", _pk(),
        sa.Column("pseudonym", sa.Text, nullable=False, unique=True),
        sa.Column("name_enc", sa.LargeBinary), sa.Column("phone_enc", sa.LargeBinary),
        sa.Column("email_enc", sa.LargeBinary),
        sa.Column("is_minor", sa.Boolean, nullable=False, server_default=sa.text("false")),
        sa.Column("guardian_consent", sa.Boolean, nullable=False, server_default=sa.text("false")),
        sa.Column("created_at", TS, nullable=False, server_default=NOW),
    )
    op.create_table(
        "students",
        sa.Column("id", pg.UUID(as_uuid=True), sa.ForeignKey("people.id"), primary_key=True),
        sa.Column("segment_code", sa.Text, nullable=False), sa.Column("level", sa.Text),
        sa.Column("first_lesson_on", sa.Date),
        sa.Column("active", sa.Boolean, nullable=False, server_default=sa.text("true")),
        sa.Column("end_reason", sa.Text), sa.Column("ended_on", sa.Date),
    )
    op.create_table(
        "videos", _pk(),
        sa.Column("format_code", sa.Text, nullable=False), sa.Column("title", sa.Text, nullable=False),
        sa.Column("published_on", sa.Date, nullable=False),
        sa.Column("production_hours", sa.Numeric(5, 2)), sa.Column("url", sa.Text),
    )
    op.create_table(
        "leads", _pk(), _uuid("person_id", "people.id", null=False),
        sa.Column("created_at", TS, nullable=False, server_default=NOW),
        sa.Column("source_code", sa.Text, nullable=False), sa.Column("segment_code", sa.Text, nullable=False),
        _uuid("video_id", "videos.id"), sa.Column("utm_campaign", sa.Text),
        sa.Column("trial_at", TS), sa.Column("converted_at", TS),
        sa.Column("lost_at", TS), sa.Column("lost_reason_code", sa.Text),
        sa.Column("last_contact_at", TS), sa.Column("note", sa.Text),
    )
    op.create_table(
        "invoices", _pk(),
        sa.Column("number", sa.Text, nullable=False, unique=True),
        sa.Column("issued_on", sa.Date, nullable=False), _uuid("student_id", "students.id"),
        sa.Column("total_eur", sa.Numeric(10, 2), nullable=False), sa.Column("note", sa.Text),
        sa.CheckConstraint("total_eur >= 0", name="ck_invoices_total"),
    )
    op.create_table(
        "payments", _pk(), _uuid("student_id", "students.id", null=False),
        sa.Column("paid_on", sa.Date, nullable=False),
        sa.Column("amount_eur", sa.Numeric(10, 2), nullable=False),
        sa.Column("method", sa.Text), _uuid("invoice_id", "invoices.id"), sa.Column("note", sa.Text),
        sa.CheckConstraint("amount_eur > 0", name="ck_payments_amount"),
    )
    op.create_index("ix_payments_paid_on", "payments", ["paid_on"])
    op.create_table(
        "lessons", _pk(),
        sa.Column("starts_at", TS, nullable=False), sa.Column("duration_min", sa.Integer, nullable=False),
        sa.Column("segment_code", sa.Text, nullable=False), sa.Column("format_code", sa.Text, nullable=False),
        sa.Column("topic", sa.Text),
        sa.Column("status", sa.Text, nullable=False, server_default=sa.text("'scheduled'")),
        sa.Column("cancelled_by", sa.Text), sa.Column("external_uid", sa.Text, unique=True),
        sa.Column("created_at", TS, nullable=False, server_default=NOW),
        sa.CheckConstraint("duration_min > 0", name="ck_lessons_duration"),
        sa.CheckConstraint("status IN ('scheduled','done','cancelled')", name="ck_lessons_status"),
        sa.CheckConstraint("cancelled_by IN ('student','teacher')", name="ck_lessons_cancelled_by"),
    )
    op.create_index("ix_lessons_starts_at", "lessons", ["starts_at"])
    op.create_table(
        "lesson_participants",
        sa.Column("lesson_id", pg.UUID(as_uuid=True), sa.ForeignKey("lessons.id", ondelete="CASCADE"),
                  primary_key=True),
        sa.Column("student_id", pg.UUID(as_uuid=True), sa.ForeignKey("students.id"), primary_key=True),
        sa.Column("price_eur", sa.Numeric(8, 2), nullable=False),
        sa.Column("status", sa.Text, nullable=False, server_default=sa.text("'booked'")),
        _uuid("payment_id", "payments.id"),
        sa.CheckConstraint("price_eur >= 0", name="ck_participants_price"),
        sa.CheckConstraint("status IN ('booked','attended','no_show','cancelled')", name="ck_participants_status"),
    )
    op.create_table(
        "lesson_requests", _pk(),
        sa.Column("created_at", TS, nullable=False, server_default=NOW),
        _uuid("person_id", "people.id", null=False), sa.Column("segment_code", sa.Text, nullable=False),
        sa.Column("requested_hours", sa.Numeric(4, 2), nullable=False),
        sa.Column("requested_week", sa.Date, nullable=False),
        sa.Column("outcome", sa.Text, nullable=False, server_default=sa.text("'open'")),
        sa.Column("decline_reason_code", sa.Text), _uuid("lesson_id", "lessons.id"), sa.Column("note", sa.Text),
        sa.CheckConstraint("requested_hours > 0", name="ck_requests_hours"),
        sa.CheckConstraint("extract(isodow from requested_week) = 1", name="ck_requests_monday"),
        sa.CheckConstraint("outcome IN ('open','accepted','declined','expired')", name="ck_requests_outcome"),
        sa.CheckConstraint("outcome <> 'declined' OR decline_reason_code IS NOT NULL",
                           name="ck_requests_decline_reason"),
    )


def downgrade() -> None:
    for t in ("lesson_requests", "lesson_participants", "lessons", "payments", "invoices",
              "leads", "videos", "students", "people"):
        op.drop_table(t)
