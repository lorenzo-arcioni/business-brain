from __future__ import annotations

from typing import Any

from brain.common.types import Evidence, Recommendation
from brain.modules.m09_fiscal.config_schema import FiscalConfig

MODULE_ID = "M09_fiscal"
TEMPLATE_LEVEL = "Hai incassato {collected} € nell'anno: oltre il {level}% della soglia di permanenza ({threshold} €)."
TEMPLATE_Q90 = "La proiezione prudente (q90) a fine anno è {q90} € e supera la soglia di permanenza di {threshold} €."
TEMPLATE_EXIT = "Hai superato la soglia di uscita immediata ({threshold} €): {collected} € incassati."
TEMPLATE_MISSING = "Parametri fiscali mancanti: {names}."
ACTION_BLOCKING = "Parlane con il commercialista prima di accettare nuove lezioni."
ACTION_WATCH = "Tieni sotto controllo gli incassi e parlane con il commercialista."
ACTION_MISSING = "Imposta i parametri in Impostazioni (valori da confermare con il commercialista)."


def _eur(x: float) -> str:
    return f"{x:,.0f}".replace(",", ".")


def fiscal_recommendations(proj: dict[str, Any], cfg: FiscalConfig) -> list[Recommendation]:
    out: list[Recommendation] = []
    th, collected = proj["thresholds"], proj["collected_eur"]
    stay = th["stay"]["eur"]
    base = [Evidence(label="Incassato nell'anno (€)", value=_eur(collected)),
            Evidence(label="Soglia di permanenza (€)", value=_eur(stay))]
    pj = proj["projected_eur"]
    if pj["status"] == "ok":
        base.append(Evidence(label="Proiezione a fine anno q10-q50-q90 (€)",
                             value=f"{_eur(pj['q10'])} - {_eur(pj['q50'])} - {_eur(pj['q90'])}",
                             estimate=None))
    for a in th["alerts"]:
        if a["code"] == "level":
            title = TEMPLATE_LEVEL.format(collected=_eur(collected), level=round(a["level"] * 100), threshold=_eur(stay))
            key, conf, ev = f"fiscal_alert:level:{a['level']}", "alta", "regola"
        elif a["code"] == "exit_reached":
            title = TEMPLATE_EXIT.format(threshold=_eur(th["exit"]["eur"]), collected=_eur(collected))
            key, conf, ev = "fiscal_alert:exit", "alta", "regola"
        else:
            title = TEMPLATE_Q90.format(q90=_eur(pj["q90"]), threshold=_eur(stay))
            key, conf, ev = "fiscal_alert:q90", "media", "osservazionale"
        out.append(Recommendation(
            module_id=MODULE_ID, kind="fiscal_alert", dedup_key=key, title=title,
            action=ACTION_BLOCKING if a["blocking"] else ACTION_WATCH, rationale=base,
            effort_hours=0.5, confidence=conf, evidence_type=ev,  # type: ignore[arg-type]
            urgency_days=7, reversible=False, blocking=a["blocking"]))
    if proj["missing_params"]:
        out.append(Recommendation(
            module_id=MODULE_ID, kind="fiscal_config_missing", dedup_key="fiscal_config_missing",
            title=TEMPLATE_MISSING.format(names=", ".join(proj["missing_params"])), action=ACTION_MISSING,
            rationale=[Evidence(label="Parametri non impostati", value=", ".join(proj["missing_params"]))],
            effort_hours=0.25, confidence="alta", evidence_type="regola"))
    return out
