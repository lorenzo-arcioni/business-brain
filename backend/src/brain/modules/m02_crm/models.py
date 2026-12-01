from __future__ import annotations

import uuid
from typing import Any

from sqlalchemy import (
    Boolean, CheckConstraint, Column, Date, ForeignKey, Integer, LargeBinary, Numeric, Table, Text, Uuid,
)

from brain.common.timeutils import utc_now
from brain.core.db import TS, metadata

Money = Numeric(10, 2)


def _pk() -> Column[Any]:
    return Column("id", Uuid, primary_key=True, default=uuid.uuid4)


people = Table(
    "people", metadata, _pk(),
    Column("pseudonym", Text, nullable=False, unique=True),
    Column("name_enc", LargeBinary), Column("phone_enc", LargeBinary), Column("email_enc", LargeBinary),
    Column("is_minor", Boolean, nullable=False, default=False),
    Column("guardian_consent", Boolean, nullable=False, default=False),
    Column("created_at", TS, nullable=False, default=utc_now),
)

students = Table(
    "students", metadata,
    Column("id", Uuid, ForeignKey("people.id"), primary_key=True),
    Column("segment_code", Text, nullable=False), Column("level", Text),
    Column("first_lesson_on", Date), Column("active", Boolean, nullable=False, default=True),
    Column("end_reason", Text), Column("ended_on", Date),
)

videos = Table(
    "videos", metadata, _pk(),
    Column("format_code", Text, nullable=False), Column("title", Text, nullable=False),
    Column("published_on", Date, nullable=False), Column("production_hours", Numeric(5, 2)),
    Column("url", Text),
)

leads = Table(
    "leads", metadata, _pk(),
    Column("person_id", Uuid, ForeignKey("people.id"), nullable=False),
    Column("created_at", TS, nullable=False, default=utc_now),
    Column("source_code", Text, nullable=False), Column("segment_code", Text, nullable=False),
    Column("video_id", Uuid, ForeignKey("videos.id")), Column("utm_campaign", Text),
    Column("trial_at", TS), Column("converted_at", TS),
    Column("lost_at", TS), Column("lost_reason_code", Text),
    Column("last_contact_at", TS), Column("note", Text),
)

invoices = Table(
    "invoices", metadata, _pk(),
    Column("number", Text, nullable=False, unique=True), Column("issued_on", Date, nullable=False),
    Column("student_id", Uuid, ForeignKey("students.id")),
    Column("total_eur", Money, nullable=False), Column("note", Text),
    CheckConstraint("total_eur >= 0", name="ck_invoices_total"),
)

payments = Table(
    "payments", metadata, _pk(),
    Column("student_id", Uuid, ForeignKey("students.id"), nullable=False),
    Column("paid_on", Date, nullable=False), Column("amount_eur", Money, nullable=False),
    Column("method", Text), Column("invoice_id", Uuid, ForeignKey("invoices.id")), Column("note", Text),
    CheckConstraint("amount_eur > 0", name="ck_payments_amount"),
)

lessons = Table(
    "lessons", metadata, _pk(),
    Column("starts_at", TS, nullable=False), Column("duration_min", Integer, nullable=False),
    Column("segment_code", Text, nullable=False), Column("format_code", Text, nullable=False),
    Column("topic", Text), Column("status", Text, nullable=False, default="scheduled"),
    Column("cancelled_by", Text), Column("external_uid", Text, unique=True),
    Column("created_at", TS, nullable=False, default=utc_now),
    CheckConstraint("duration_min > 0", name="ck_lessons_duration"),
    CheckConstraint("status IN ('scheduled','done','cancelled')", name="ck_lessons_status"),
    CheckConstraint("cancelled_by IN ('student','teacher')", name="ck_lessons_cancelled_by"),
)

lesson_participants = Table(
    "lesson_participants", metadata,
    Column("lesson_id", Uuid, ForeignKey("lessons.id", ondelete="CASCADE"), primary_key=True),
    Column("student_id", Uuid, ForeignKey("students.id"), primary_key=True),
    Column("price_eur", Numeric(8, 2), nullable=False),
    Column("status", Text, nullable=False, default="booked"),
    Column("payment_id", Uuid, ForeignKey("payments.id")),
    CheckConstraint("price_eur >= 0", name="ck_participants_price"),
    CheckConstraint("status IN ('booked','attended','no_show','cancelled')", name="ck_participants_status"),
)

lesson_requests = Table(
    "lesson_requests", metadata, _pk(),
    Column("created_at", TS, nullable=False, default=utc_now),
    Column("person_id", Uuid, ForeignKey("people.id"), nullable=False),
    Column("segment_code", Text, nullable=False),
    Column("requested_hours", Numeric(4, 2), nullable=False),
    Column("requested_week", Date, nullable=False),
    Column("outcome", Text, nullable=False, default="open"),
    Column("decline_reason_code", Text),
    Column("lesson_id", Uuid, ForeignKey("lessons.id")), Column("note", Text),
    CheckConstraint("requested_hours > 0", name="ck_requests_hours"),
    CheckConstraint("outcome IN ('open','accepted','declined','expired')", name="ck_requests_outcome"),
    CheckConstraint("outcome <> 'declined' OR decline_reason_code IS NOT NULL", name="ck_requests_decline_reason"),
)
