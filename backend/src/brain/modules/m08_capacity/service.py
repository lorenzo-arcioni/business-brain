"""M08: accesso ai dati e piano del giorno. Legge M02 e M05 solo via SQL sul metadata."""
from __future__ import annotations

import re
from collections import defaultdict
from datetime import date, datetime, time, timedelta, timezone
from typing import Any
from zoneinfo import ZoneInfo

from sqlalchemy import Connection, func, insert, select, update

from brain.common.dp import get_table, latest_run_id
from brain.common.timeutils import as_utc
from brain.core.db import metadata, module_state, taxonomies
from brain.modules.m08_capacity import plan as pl
from brain.modules.m08_capacity.config_schema import CapacityConfig
from brain.modules.m08_capacity.models import day_logs, time_logs

CODE_RE = re.compile(r"^[a-z0-9_]{1,40}$")


class InvalidInput(ValueError):
    pass


# ---- registrazione ----
def _check_category(conn: Connection, code: str, log_on: date) -> None:
    rows = conn.execute(select(taxonomies.c.code, taxonomies.c.archived)
                        .where(taxonomies.c.kind == "time_category")).all()
    if not rows:  # tassonomie non ancora seminate: si accettano codici ben formati
        if not CODE_RE.match(code):
            raise InvalidInput(f"Codice di categoria non valido: {code}")
        return
    found = {r.code: r.archived for r in rows}
    if code not in found:
        raise InvalidInput(f"Categoria di tempo sconosciuta: {code}")
    if found[code]:
        has = conn.execute(select(time_logs.c.id).where(time_logs.c.log_on == log_on,
                                                        time_logs.c.category_code == code)).first()
        if has is None:
            raise InvalidInput(f"Categoria archiviata: {code}")


def save_quick(conn: Connection, log_on: date, hours: dict[str, float], energy: int | None,
               note: str | None) -> None:
    for code, h in hours.items():
        if not 0 <= h <= 24:
            raise InvalidInput(f"Ore fuori dai limiti (0-24) per {code}")
        _check_category(conn, code, log_on)
    for code, h in hours.items():
        cond = (time_logs.c.log_on == log_on, time_logs.c.category_code == code, time_logs.c.source == "manual")
        if conn.execute(select(time_logs.c.id).where(*cond)).first():
            conn.execute(update(time_logs).where(*cond).values(hours=round(h, 2)))
        else:
            conn.execute(insert(time_logs).values(log_on=log_on, category_code=code, hours=round(h, 2),
                                                  source="manual"))
    if energy is not None or note is not None:
        exists = conn.execute(select(day_logs.c.log_on).where(day_logs.c.log_on == log_on)).first()
        vals = {k: v for k, v in (("energy", energy), ("note", note)) if v is not None}
        if exists:
            conn.execute(update(day_logs).where(day_logs.c.log_on == log_on).values(**vals))
        else:
            conn.execute(insert(day_logs).values(log_on=log_on, **vals))


def list_logs(conn: Connection, date_from: date, date_to: date) -> list[dict[str, Any]]:
    days: dict[date, dict[str, Any]] = {}
    q = select(time_logs).where(time_logs.c.log_on >= date_from, time_logs.c.log_on <= date_to)
    for r in conn.execute(q).mappings():
        d = days.setdefault(r["log_on"], {"date": r["log_on"], "hours": defaultdict(float), "energy": None})
        d["hours"][r["category_code"]] += float(r["hours"])
    for r in conn.execute(select(day_logs).where(day_logs.c.log_on >= date_from, day_logs.c.log_on <= date_to)
                          ).mappings():
        days.setdefault(r["log_on"], {"date": r["log_on"], "hours": {}, "energy": None})["energy"] = r["energy"]
    return [{**d, "hours": dict(d["hours"])} for _, d in sorted(days.items())]


# ---- letture per il piano ----
def lesson_hours_by_day(conn: Connection, monday: date, tz: ZoneInfo) -> dict[date, float]:
    t = get_table("lessons")
    start = datetime.combine(monday, time.min, tzinfo=tz).astimezone(timezone.utc)
    end = datetime.combine(monday + timedelta(days=7), time.min, tzinfo=tz).astimezone(timezone.utc)
    out: dict[date, float] = defaultdict(float)
    q = select(t.c.starts_at, t.c.duration_min).where(
        t.c.status.in_(("scheduled", "done")), t.c.starts_at >= start, t.c.starts_at < end)
    for r in conn.execute(q):
        out[as_utc(r.starts_at).astimezone(tz).date()] += r.duration_min / 60  # una volta per lezione
    return dict(out)


def content_hours_done(conn: Connection, cfg: CapacityConfig, monday: date, today: date) -> float:
    q = select(func.coalesce(func.sum(time_logs.c.hours), 0.0)).where(
        time_logs.c.log_on >= monday, time_logs.c.log_on < today,
        time_logs.c.category_code.in_(cfg.content_categories))
    return float(conn.execute(q).scalar() or 0.0)


def work_hours_daily(conn: Connection, cfg: CapacityConfig, today: date) -> dict[date, float]:
    start = today - timedelta(days=7 * cfg.wellbeing_weeks - 1)
    out: dict[date, float] = defaultdict(float)
    q = select(time_logs.c.log_on, time_logs.c.hours).where(
        time_logs.c.log_on >= start, time_logs.c.log_on <= today,
        time_logs.c.category_code.not_in(cfg.non_work_categories))
    for r in conn.execute(q):
        out[r.log_on] += float(r.hours)
    return dict(out)


def demand_for_week(conn: Connection, monday: date) -> dict[str, Any] | None:
    """Domanda prevista (somma dei segmenti) dall'ultimo run di M05; None se M05 manca o non ha stime."""
    ms = conn.execute(select(module_state.c.enabled).where(module_state.c.module_id == "M05_demand")).first()
    t = metadata.tables.get("dp_demand_forecast")
    if (ms is not None and not ms[0]) or t is None:
        return None
    run = latest_run_id(conn, "M05_demand")
    if run is None:
        return None
    rows = conn.execute(select(t).where(t.c.run_id == run, t.c.week_start == monday,
                                        t.c.status.in_(("ok", "fallback")))).mappings().all()
    if not rows:
        return None
    return {"q10": sum(float(r["q10"]) for r in rows), "q50": sum(float(r["q50"]) for r in rows),
            "q90": sum(float(r["q90"]) for r in rows), "fallback": any(r["status"] == "fallback" for r in rows)}


# ---- piano ----
def build_plan(conn: Connection, cfg: CapacityConfig, today: date, tz: ZoneInfo) -> dict[str, Any]:
    wd = today.weekday()
    monday = today - timedelta(days=wd)
    h_soft, h_max = cfg.h_soft_by_weekday, cfg.h_max_by_weekday
    lessons = lesson_hours_by_day(conn, monday, tz)
    working = [i for i in range(7) if h_max[i] > 0]
    c_week = pl.content_week_target(cfg.videos_per_month, cfg.hours_per_video, cfg.content_share,
                                    sum(min(h_soft[i], h_max[i]) for i in working))
    done = content_hours_done(conn, cfg, monday, today)
    trip = pl.wellbeing_tripped(work_hours_daily(conn, cfg, today), today, sum(h_soft) / 7, cfg.wellbeing_weeks)
    day = pl.compute_day(
        h_soft=h_soft[wd], h_max=h_max[wd], lesson_h=lessons.get(today, 0.0), prep_ratio=cfg.prep_ratio,
        admin_per_day=cfg.admin_hours_per_lesson_day, content_week=c_week, content_done=done,
        working_days_left=sum(1 for i in working if i >= wd), wellbeing_trip=trip)
    capacity = pl.weekly_capacity(h_soft, c_week, cfg.admin_hours_per_lesson_day, len(working), cfg.prep_ratio)
    demand = demand_for_week(conn, monday)
    press = pl.pressure(demand["q10"], demand["q90"], capacity, cfg.free_capacity_ratio) if demand else None
    r2 = lambda x: round(x, 2)  # noqa: E731
    return {
        "plan_on": today, "weekday": wd, "h_soft": h_soft[wd], "h_max": h_max[wd],
        "hours": {"lesson_teach": r2(day.lesson_h), "lesson_prep": r2(day.prep_h), "admin_comms": r2(day.admin_h),
                  "content": r2(day.content_h)},
        "fixed_h": r2(day.fixed_h), "total_h": r2(day.total_h), "alerts": day.alerts,
        "week": {
            "monday": monday, "content_target": r2(c_week), "content_done": r2(done),
            "capacity_hours": r2(capacity), "pressure": press,
            "demand": {k: (r2(v) if isinstance(v, float) else v) for k, v in demand.items()} if demand else None,
            "days": [{"date": monday + timedelta(days=i), "h_soft": h_soft[i], "h_max": h_max[i],
                      "lesson_h": r2(lessons.get(monday + timedelta(days=i), 0.0))} for i in range(7)],
        },
    }
