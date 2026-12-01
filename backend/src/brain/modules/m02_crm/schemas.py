from __future__ import annotations

import uuid
from datetime import date, datetime
from decimal import Decimal
from typing import Literal

from pydantic import BaseModel, Field

Eur = Decimal


class TaxonomyIn(BaseModel):
    kind: str
    code: str
    label: str
    sort: int = 0


class PersonIn(BaseModel):
    name: str | None = None
    phone: str | None = None
    email: str | None = None
    is_minor: bool = False
    guardian_consent: bool = False


class LeadIn(BaseModel):
    person_id: uuid.UUID
    source_code: str
    segment_code: str
    video_id: uuid.UUID | None = None
    utm_campaign: str | None = None
    note: str | None = None


class LeadEventIn(BaseModel):
    kind: Literal["contact", "trial", "convert", "lose"]
    reason_code: str | None = None
    level: str | None = None


class StudentIn(BaseModel):
    person_id: uuid.UUID
    segment_code: str
    level: str | None = None
    first_lesson_on: date | None = None


class StudentPatch(BaseModel):
    segment_code: str | None = None
    level: str | None = None
    active: bool | None = None
    end_reason: str | None = None
    ended_on: date | None = None


class VideoIn(BaseModel):
    format_code: str
    title: str
    published_on: date
    production_hours: Decimal | None = Field(default=None, ge=0, max_digits=5, decimal_places=2)
    url: str | None = None


class ParticipantIn(BaseModel):
    student_id: uuid.UUID
    price_eur: Decimal = Field(ge=0, max_digits=8, decimal_places=2)


class ParticipantsIn(BaseModel):
    participants: list[ParticipantIn]


class LessonIn(BaseModel):
    starts_at: datetime
    duration_min: int = Field(gt=0, le=720)
    segment_code: str
    format_code: str
    topic: str | None = None
    participants: list[ParticipantIn] = []


class LessonPatch(BaseModel):
    segment_code: str | None = None
    format_code: str | None = None
    topic: str | None = None


class CloseIn(BaseModel):
    outcomes: dict[uuid.UUID, Literal["attended", "no_show", "cancelled"]]


class CancelIn(BaseModel):
    cancelled_by: Literal["student", "teacher"]


class RequestIn(BaseModel):
    person_id: uuid.UUID
    segment_code: str
    requested_hours: Decimal = Field(gt=0, max_digits=4, decimal_places=2)
    requested_week: date
    note: str | None = None


class ResolveIn(BaseModel):
    outcome: Literal["accepted", "declined", "expired"]
    decline_reason_code: str | None = None
    lesson_id: uuid.UUID | None = None
    note: str | None = None


class InvoiceIn(BaseModel):
    number: str
    issued_on: date
    total_eur: Decimal = Field(ge=0, max_digits=10, decimal_places=2)
    student_id: uuid.UUID | None = None
    note: str | None = None


class PaymentIn(BaseModel):
    student_id: uuid.UUID
    paid_on: date
    amount_eur: Decimal = Field(gt=0, max_digits=10, decimal_places=2)
    method: str | None = None
    invoice_id: uuid.UUID | None = None
    note: str | None = None


class IcsIn(BaseModel):
    content: str


class CsvIn(BaseModel):
    content: str
    mapping: dict[str, str]
    delimiter: str | None = Field(default=None, max_length=1)
    date_format: str | None = None
    dry_run: bool = False
