from __future__ import annotations

from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field

Confidence = Literal["alta", "media", "bassa", "insufficiente"]
EvidenceType = Literal["osservazionale", "sperimentale", "regola"]


class Estimate(BaseModel):
    """Numero stimato. Se status è «insufficient» i campi numerici sono None."""

    mean: float | None = None
    lo80: float | None = None
    hi80: float | None = None
    n: int
    status: Literal["ok", "insufficient"]


class Evidence(BaseModel):
    label: str
    value: str
    estimate: Estimate | None = None


class Recommendation(BaseModel):
    module_id: str
    kind: str
    dedup_key: str
    title: str
    action: str
    rationale: list[Evidence] = Field(default_factory=list)
    expected_value: Estimate | None = None
    effort_hours: float = 0.0
    confidence: Confidence
    evidence_type: EvidenceType
    urgency_days: int | None = None
    reversible: bool = True
    blocking: bool = False
    expires_at: datetime | None = None
    config_version: int | None = None
    module_version: str | None = None
