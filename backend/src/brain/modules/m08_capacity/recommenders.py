from __future__ import annotations

from typing import Any

from brain.common.types import Evidence, Recommendation
from brain.modules.m08_capacity.config_schema import CapacityConfig

MODULE_ID = "M08_capacity"
TEMPLATE_SATURATED = "Domanda oltre la capacità: prevista {d} h contro {c} h disponibili."
ACTION_SATURATED = "Valuta di alzare il prezzo o di selezionare le richieste."
TEMPLATE_FREE = "Capacità libera: domanda prevista {d} h contro {c} h disponibili."
ACTION_FREE = "Dedica più ore a contenuti e promozione."
TEMPLATE_OVERLOAD = "Sovraccarico oggi: lezioni, preparazione e amministrazione richiedono {f} h, il limite è {m} h."
ACTION_OVERLOAD = "Sposta o riduci una lezione, oppure riduci la preparazione."
TEMPLATE_REST = "Lezioni fissate in un giorno di riposo ({f} h)."
TEMPLATE_WELLBEING = "Da {w} settimane lavori più delle ore consigliate: i contenuti di oggi sono sospesi."
ACTION_WELLBEING = "Programma più riposo questa settimana."


def _f(x: float) -> str:
    return f"{x:.1f}".replace(".", ",")


def recommendations(plan: dict[str, Any], cfg: CapacityConfig) -> list[Recommendation]:
    out: list[Recommendation] = []
    wk, today = plan["week"], plan["plan_on"]
    if wk["pressure"] and wk["demand"]:
        d, c, sat = wk["demand"], wk["capacity_hours"], wk["pressure"] == "saturated"
        out.append(Recommendation(
            module_id=MODULE_ID, kind="capacity_pressure", dedup_key=f"capacity_pressure:{wk['pressure']}:{wk['monday']}",
            title=(TEMPLATE_SATURATED if sat else TEMPLATE_FREE).format(d=_f(d["q50"]), c=_f(c)),
            action=ACTION_SATURATED if sat else ACTION_FREE,
            rationale=[Evidence(label="Domanda prevista (q10-q50-q90, h)",
                                value=f"{_f(d['q10'])} - {_f(d['q50'])} - {_f(d['q90'])}"
                                      + (" (stima manuale)" if d["fallback"] else "")),
                       Evidence(label="Capacità di lezione settimanale (h)", value=_f(c))],
            effort_hours=0.5, confidence="bassa" if d["fallback"] else "media", evidence_type="regola",
            urgency_days=7, reversible=True))
    alerts = plan["alerts"]
    if "overload" in alerts:
        title = (TEMPLATE_REST.format(f=_f(plan["fixed_h"])) if "rest_day_lessons" in alerts
                 else TEMPLATE_OVERLOAD.format(f=_f(plan["fixed_h"]), m=_f(plan["h_max"])))
        out.append(Recommendation(
            module_id=MODULE_ID, kind="overload", dedup_key=f"overload:day:{today}", title=title,
            action=ACTION_OVERLOAD,
            rationale=[Evidence(label="Ore fisse oggi", value=_f(plan["fixed_h"])),
                       Evidence(label="Limite massimo", value=_f(plan["h_max"]))],
            effort_hours=0.25, confidence="alta", evidence_type="regola", urgency_days=0))
    if "wellbeing" in alerts:
        out.append(Recommendation(
            module_id=MODULE_ID, kind="overload", dedup_key=f"overload:wellbeing:{wk['monday']}",
            title=TEMPLATE_WELLBEING.format(w=cfg.wellbeing_weeks), action=ACTION_WELLBEING,
            rationale=[Evidence(label="Settimane consecutive sopra le ore consigliate",
                                value=str(cfg.wellbeing_weeks))],
            effort_hours=0.0, confidence="alta", evidence_type="regola", urgency_days=0))
    return out
