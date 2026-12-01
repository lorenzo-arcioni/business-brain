from __future__ import annotations

from datetime import date

from pydantic import BaseModel, Field


class QuickIn(BaseModel):
    log_on: date | None = None
    hours: dict[str, float] = {}
    energy: int | None = Field(default=None, ge=1, le=5)
    note: str | None = None
