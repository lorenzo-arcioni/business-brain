from __future__ import annotations

import uuid
from typing import Any, Literal

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel

from brain.common.timeutils import utc_now
from brain.modules.m12_recommender import collect, service

router = APIRouter(tags=["recommender"])


class FeedbackIn(BaseModel):
    status: Literal["accepted", "ignored", "disagreed"]
    note: str | None = None


@router.get("/briefing")
def get_briefing(request: Request) -> Any:
    """Ricalcola i candidati, aggiorna le card e restituisce il briefing."""
    st = request.app.state
    cfg = st.plane.snapshot(service.MODULE_ID)
    now = utc_now()
    candidates = collect.collect_candidates(st.engine, st.registry, st.plane, now)
    with st.engine.begin() as conn:
        service.store_candidates(conn, cfg, candidates, now, st.plane.config_version())
        return service.build_briefing(conn, cfg, now)


@router.get("/recommendations")
def get_recommendations(request: Request, status: str | None = None) -> Any:
    with request.app.state.engine.connect() as conn:
        return service.list_recommendations(conn, status)


@router.post("/recommendations/{rec_id}/feedback")
def post_feedback(rec_id: uuid.UUID, body: FeedbackIn, request: Request) -> Any:
    try:
        with request.app.state.engine.begin() as conn:
            return service.record_feedback(conn, rec_id, body.status, body.note, utc_now())
    except service.NotFound as e:
        raise HTTPException(404, str(e)) from e
    except service.Conflict as e:
        raise HTTPException(409, str(e)) from e
