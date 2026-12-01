"""M08: regole di 17.6 come funzioni pure (nessun accesso al DB)."""
from __future__ import annotations

from collections.abc import Mapping
from dataclasses import dataclass, field
from datetime import date, timedelta

WEEKS_PER_MONTH = 4.345
EPS = 1e-9


@dataclass
class DayPlan:
    h_target: float
    lesson_h: float
    prep_h: float
    admin_h: float
    content_h: float
    alerts: list[str] = field(default_factory=list)

    @property
    def fixed_h(self) -> float:
        return self.lesson_h + self.prep_h + self.admin_h

    @property
    def total_h(self) -> float:
        return self.fixed_h + self.content_h


def content_week_target(videos_per_month: float, hours_per_video: float, content_share: float,
                        working_h_sum: float) -> float:
    return max(videos_per_month * hours_per_video / WEEKS_PER_MONTH, content_share * working_h_sum)


def compute_day(*, h_soft: float, h_max: float, lesson_h: float, prep_ratio: float, admin_per_day: float,
                content_week: float, content_done: float, working_days_left: int,
                wellbeing_trip: bool) -> DayPlan:
    alerts: list[str] = []
    target = min(h_soft, h_max) if h_max > 0 else 0.0
    prep = prep_ratio * lesson_h
    admin = admin_per_day if lesson_h > 0 else 0.0
    fixed = lesson_h + prep + admin
    if h_max <= 0 and lesson_h > 0:
        alerts.append("rest_day_lessons")
    if fixed > h_max + EPS:
        alerts.append("overload")
    residual = target - fixed
    content = 0.0
    if wellbeing_trip:
        alerts.append("wellbeing")
    elif h_max > 0 and residual > 0:
        wanted = (content_week - content_done) / max(working_days_left, 1)
        content = min(max(wanted, 0.0), residual)
    return DayPlan(target, lesson_h, prep, admin, content, alerts)


def wellbeing_tripped(daily: Mapping[date, float], today: date, soft_avg: float, weeks: int) -> bool:
    """Vero se la media giornaliera dei 7 giorni supera soft_avg in ognuna delle ultime `weeks` settimane."""
    for k in range(weeks):
        end = today - timedelta(days=7 * k)
        if sum(daily.get(end - timedelta(days=i), 0.0) for i in range(7)) / 7 <= soft_avg:
            return False
    return True


def weekly_capacity(h_soft: list[float], content_week: float, admin_per_day: float, working_days: int,
                    prep_ratio: float) -> float:
    return max((sum(h_soft) - content_week - admin_per_day * working_days) / (1 + prep_ratio), 0.0)


def pressure(d_q10: float, d_q90: float, capacity: float, free_ratio: float) -> str | None:
    if d_q10 > capacity:
        return "saturated"
    if d_q90 < free_ratio * capacity:
        return "free"
    return None
