from __future__ import annotations

import uuid
from datetime import date

from pydantic import BaseModel, Field


class DecisionIn(BaseModel):
    question: str = Field(min_length=1)
    chosen: str = Field(min_length=1)
    hypothesis: str | None = None
    predicted_prob: float | None = Field(default=None, ge=0, le=1)
    horizon_on: date | None = None
    recommendation_id: uuid.UUID | None = None


class DecisionPatch(BaseModel):
    question: str | None = Field(default=None, min_length=1)
    chosen: str | None = Field(default=None, min_length=1)
    hypothesis: str | None = None
    predicted_prob: float | None = Field(default=None, ge=0, le=1)
    horizon_on: date | None = None


class ResolveIn(BaseModel):
    outcome: bool
