from __future__ import annotations

import uuid
from collections.abc import Callable
from datetime import date
from typing import Any

from cryptography.fernet import Fernet
from fastapi import APIRouter, Depends, HTTPException, Query, Request
from sqlalchemy import Connection

from brain.core.db import get_settings
from brain.core.security import CryptoError, make_fernet
from brain.modules.m02_crm import imports as imp
from brain.modules.m02_crm import lessons as les
from brain.modules.m02_crm import service as svc
from brain.modules.m02_crm.schemas import (
    CancelIn, CloseIn, CsvIn, IcsIn, InvoiceIn, LeadEventIn, LeadIn, LessonIn, LessonPatch, ParticipantsIn,
    PaymentIn, PersonIn, RequestIn, ResolveIn, StudentIn, StudentPatch, TaxonomyIn, VideoIn,
)

MODULE_ID = "M02_crm"


def _ensure_seed(request: Request) -> None:
    """Semina le tassonomie di default alla prima chiamata dopo l'avvio (idempotente)."""
    if getattr(request.app.state, "crm_seeded", False):
        return
    with request.app.state.engine.begin() as conn:
        svc.seed_taxonomies(conn)
    request.app.state.crm_seeded = True


router = APIRouter(tags=["crm"], dependencies=[Depends(_ensure_seed)])


def _call(request: Request, fn: Callable[[Connection], Any]) -> Any:
    try:
        with request.app.state.engine.begin() as conn:
            return fn(conn)
    except svc.NotFound as e:
        raise HTTPException(404, str(e)) from e
    except svc.Conflict as e:
        raise HTTPException(409, str(e)) from e
    except svc.Invalid as e:
        raise HTTPException(422, e.detail or str(e)) from e
    except CryptoError as e:
        raise HTTPException(500, str(e)) from e


def _fernet(request: Request) -> Fernet:
    f = getattr(request.app.state, "fernet", None)
    return f if f is not None else make_fernet(get_settings().fernet_key)


def _charge(request: Request) -> bool:
    return bool(request.app.state.plane.snapshot(MODULE_ID).charge_no_show)


# ---- tassonomie ----
@router.get("/taxonomies")
def get_taxonomies(request: Request, kind: str | None = None, include_archived: bool = False) -> Any:
    return _call(request, lambda c: svc.list_taxonomies(c, kind, include_archived))


@router.post("/taxonomies", status_code=201)
def post_taxonomy(body: TaxonomyIn, request: Request) -> Any:
    return _call(request, lambda c: svc.add_taxonomy(c, body.kind, body.code, body.label, body.sort))


@router.post("/taxonomies/{kind}/{code}/archive")
def archive_taxonomy(kind: str, code: str, request: Request) -> Any:
    return _call(request, lambda c: svc.set_archived(c, kind, code, True))


@router.post("/taxonomies/{kind}/{code}/restore")
def restore_taxonomy(kind: str, code: str, request: Request) -> Any:
    return _call(request, lambda c: svc.set_archived(c, kind, code, False))


# ---- persone e lead ----
@router.post("/people", status_code=201)
def post_person(body: PersonIn, request: Request) -> Any:
    return _call(request, lambda c: svc.create_person(c, _fernet(request), **body.model_dump()))


@router.get("/people")
def get_people(request: Request) -> Any:
    return _call(request, svc.list_people)


@router.get("/people/{person_id}/contacts")
def get_contacts(person_id: uuid.UUID, request: Request) -> Any:
    return _call(request, lambda c: svc.get_contacts(c, _fernet(request), person_id))


@router.post("/leads", status_code=201)
def post_lead(body: LeadIn, request: Request) -> Any:
    return _call(request, lambda c: svc.create_lead(c, **body.model_dump()))


@router.get("/leads")
def get_leads(request: Request, open_only: bool = False) -> Any:
    return _call(request, lambda c: svc.list_leads(c, open_only))


@router.post("/leads/{lead_id}/events")
def post_lead_event(lead_id: uuid.UUID, body: LeadEventIn, request: Request) -> Any:
    return _call(request, lambda c: svc.lead_event(c, lead_id, body.kind, reason_code=body.reason_code,
                                                   level=body.level))


# ---- studenti e video ----
@router.post("/students", status_code=201)
def post_student(body: StudentIn, request: Request) -> Any:
    return _call(request, lambda c: svc.create_student(c, **body.model_dump()))


@router.get("/students")
def get_students(request: Request, active_only: bool = False) -> Any:
    return _call(request, lambda c: svc.list_students(c, active_only))


@router.patch("/students/{student_id}")
def patch_student(student_id: uuid.UUID, body: StudentPatch, request: Request) -> Any:
    return _call(request, lambda c: svc.update_student(c, student_id, body.model_dump(exclude_unset=True)))


@router.post("/videos", status_code=201)
def post_video(body: VideoIn, request: Request) -> Any:
    return _call(request, lambda c: svc.create_video(c, **body.model_dump()))


@router.get("/videos")
def get_videos(request: Request) -> Any:
    return _call(request, svc.list_videos)


# ---- lezioni ----
@router.post("/lessons", status_code=201)
def post_lesson(body: LessonIn, request: Request) -> Any:
    charge = _charge(request)
    return _call(request, lambda c: les.create_lesson(c, charge_no_show=charge, **body.model_dump()))


@router.get("/lessons")
def get_lessons(request: Request, date_from: date | None = Query(None, alias="from"),
                date_to: date | None = Query(None, alias="to"), status: str | None = None) -> Any:
    charge = _charge(request)
    return _call(request, lambda c: les.list_lessons(c, date_from=date_from, date_to=date_to, status=status,
                                                     charge_no_show=charge))


@router.patch("/lessons/{lesson_id}")
def patch_lesson(lesson_id: uuid.UUID, body: LessonPatch, request: Request) -> Any:
    charge = _charge(request)
    return _call(request, lambda c: les.update_lesson(c, lesson_id, body.model_dump(exclude_unset=True), charge))


@router.put("/lessons/{lesson_id}/participants")
def put_participants(lesson_id: uuid.UUID, body: ParticipantsIn, request: Request) -> Any:
    charge = _charge(request)
    return _call(request, lambda c: les.set_participants(
        c, lesson_id, [p.model_dump() for p in body.participants], charge))


@router.post("/lessons/{lesson_id}/close")
def close_lesson(lesson_id: uuid.UUID, body: CloseIn, request: Request) -> Any:
    charge = _charge(request)
    return _call(request, lambda c: les.close_lesson(c, lesson_id, body.outcomes, charge))


@router.post("/lessons/{lesson_id}/cancel")
def cancel_lesson(lesson_id: uuid.UUID, body: CancelIn, request: Request) -> Any:
    charge = _charge(request)
    return _call(request, lambda c: les.cancel_lesson(c, lesson_id, body.cancelled_by, charge))


@router.get("/stats/weekly")
def get_weekly(request: Request, date_from: date | None = Query(None, alias="from"),
               date_to: date | None = Query(None, alias="to")) -> Any:
    charge = _charge(request)
    return _call(request, lambda c: les.weekly_stats(c, date_from=date_from, date_to=date_to,
                                                     charge_no_show=charge))


# ---- richieste ----
@router.post("/requests", status_code=201)
def post_request(body: RequestIn, request: Request) -> Any:
    return _call(request, lambda c: les.create_request(c, **body.model_dump()))


@router.get("/requests")
def get_requests(request: Request, outcome: str | None = None) -> Any:
    return _call(request, lambda c: les.list_requests(c, outcome))


@router.post("/requests/{request_id}/resolve")
def resolve_request(request_id: uuid.UUID, body: ResolveIn, request: Request) -> Any:
    return _call(request, lambda c: les.resolve_request(c, request_id, **body.model_dump()))


# ---- soldi ----
@router.post("/invoices", status_code=201)
def post_invoice(body: InvoiceIn, request: Request) -> Any:
    return _call(request, lambda c: svc.create_invoice(c, **body.model_dump()))


@router.get("/invoices")
def get_invoices(request: Request) -> Any:
    return _call(request, svc.list_invoices)


@router.post("/payments", status_code=201)
def post_payment(body: PaymentIn, request: Request) -> Any:
    return _call(request, lambda c: svc.create_payment(c, **body.model_dump()))


@router.get("/payments")
def get_payments(request: Request, year: int | None = None) -> Any:
    return _call(request, lambda c: svc.list_payments(c, year))


# ---- import ----
@router.post("/import/ics")
def import_ics(body: IcsIn, request: Request) -> Any:
    return _call(request, lambda c: imp.import_ics(c, body.content))


@router.post("/import/payments-csv")
def import_payments(body: CsvIn, request: Request) -> Any:
    return _call(request, lambda c: imp.import_payments_csv(
        c, body.content, body.mapping, delimiter=body.delimiter, date_format=body.date_format,
        dry_run=body.dry_run))
