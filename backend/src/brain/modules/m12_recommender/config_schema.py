from brain.core.config_plane import ModuleConfig, Param


class RecommenderConfig(ModuleConfig):
    max_actions: int = Param(3, min=1, max=10, label="Azioni nel briefing", group="Briefing")
    max_missing: int = Param(2, min=0, max=5, label="Card «dato mancante» nel briefing", group="Briefing")
    cooldown_days: int = Param(14, min=0, max=90, unit="giorni", group="Ranking",
                               label="Giorni di silenzio dopo un rifiuto o un'azione ignorata")
    accepted_dedup_days: int = Param(7, min=0, max=90, unit="giorni", group="Ranking",
                                     label="Giorni senza ripetere una card già eseguita")
    base_priority: float = Param(1.0, min=0.01, max=1000, group="Ranking",
                                 label="Priorità di base (card senza valore atteso)")
    weight_high: float = Param(1.0, min=0, max=2, group="Ranking", label="Peso confidenza alta")
    weight_medium: float = Param(0.8, min=0, max=2, group="Ranking", label="Peso confidenza media")
    weight_low: float = Param(0.5, min=0, max=2, group="Ranking", label="Peso confidenza bassa")
    alert_kinds: list[str] = Param(["fiscal_alert", "overload"], group="Briefing",
                                   label="Tipi di card mostrati come allarmi")
    lessons_window_days: int = Param(14, min=1, max=90, unit="giorni", group="Dati mancanti",
                                     label="Finestra per «nessuna lezione registrata»")
