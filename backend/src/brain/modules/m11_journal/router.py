from __future__ import annotations

import uuid
from collections.abc import Callable
from typing import Any

from fastapi import APIRouter, HTTPException, Request
from sqlalchemy import Connection

from brain.modules.m11_journal import service as svc
from brain.modules.m11_journal.schemas import DecisionIn, DecisionPatch, ResolveIn

router = APIRouter(tags=["journal"])
MODULE_ID = "M11_journal"


def _call(request: Request, fn: Callable[[Connection], Any]) -> Any:
    try:
        with request.app.state.engine.begin() as conn:
            return fn(conn)
    except svc.NotFound as e:
        raise HTTPException(404, str(e)) from e
    except svc.Conflict as e:
        raise HTTPException(409, str(e)) from e


@router.post("/decisions", status_code=201)
def post_decision(body: DecisionIn, request: Request) -> Any:
    return _call(request, lambda c: svc.create_decision(c, **body.model_dump()))


@router.get("/decisions")
def get_decisions(request: Request, resolved: bool | None = None) -> Any:
    return _call(request, lambda c: svc.list_decisions(c, resolved))


@router.get("/decisions/{decision_id}")
def get_decision(decision_id: uuid.UUID, request: Request) -> Any:
    return _call(request, lambda c: svc.get_decision(c, decision_id))


@router.patch("/decisions/{decision_id}")
def patch_decision(decision_id: uuid.UUID, body: DecisionPatch, request: Request) -> Any:
    return _call(request, lambda c: svc.update_decision(c, decision_id, body.model_dump(exclude_unset=True)))


@router.post("/decisions/{decision_id}/resolve")
def resolve(decision_id: uuid.UUID, body: ResolveIn, request: Request) -> Any:
    return _call(request, lambda c: svc.resolve_decision(c, decision_id, body.outcome))


@router.delete("/decisions/{decision_id}")
def remove(decision_id: uuid.UUID, request: Request) -> Any:
    _call(request, lambda c: svc.delete_decision(c, decision_id))
    return {"deleted": str(decision_id)}


@router.get("/calibration")
def get_calibration(request: Request) -> Any:
    cfg = request.app.state.plane.snapshot(MODULE_ID)
    return _call(request, lambda c: svc.calibration(c, cfg.min_decisions_for_brier))
