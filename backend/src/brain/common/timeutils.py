from __future__ import annotations

from datetime import date, datetime, timedelta, timezone
from zoneinfo import ZoneInfo

ROME = ZoneInfo("Europe/Rome")


def utc_now() -> datetime:
    return datetime.now(timezone.utc)


def as_utc(dt: datetime) -> datetime:
    """Un datetime naive (es. letto da SQLite) è considerato UTC."""
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def local_date(dt: datetime) -> date:
    return as_utc(dt).astimezone(ROME).date()


def monday_of(d: date) -> date:
    return d - timedelta(days=d.weekday())


def week_start(dt: datetime) -> date:
    return monday_of(local_date(dt))
