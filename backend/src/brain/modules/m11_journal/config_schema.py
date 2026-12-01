from brain.core.config_plane import ModuleConfig, Param


class JournalConfig(ModuleConfig):
    min_decisions_for_brier: int = Param(1, min=1, max=100, label="Decisioni minime per il punteggio di Brier",
                                         group="Calibrazione")
