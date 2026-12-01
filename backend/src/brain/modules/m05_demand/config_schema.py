from brain.core.config_plane import ModuleConfig, Param


class DemandConfig(ModuleConfig):
    alpha: float = Param(0.3, min=0.01, max=1.0, label="Reattività del livello (alpha)", group="Modello",
                         help="Peso dell'ultima settimana nella media mobile esponenziale. [IPOTESI]")
    min_weeks: int = Param(6, min=2, max=52, unit="settimane", label="Settimane minime di storico", group="Soglie")
    min_sigma: float = Param(0.25, min=0.01, max=2.0, label="Incertezza minima (σ dei log-rapporti)",
                             group="Modello")
    horizon_weeks: int = Param(8, min=1, max=26, unit="settimane", label="Orizzonte di previsione",
                               group="Modello")
    fallback_weekly_hours: dict[str, float] = Param(
        {}, label="Ore settimanali stimate a mano per segmento", group="Fallback",
        help="Usate solo se lo storico non basta. Esempio: {\"univ_python\": 4}.")

    def cross_validate(self) -> None:
        if any(v < 0 for v in self.fallback_weekly_hours.values()):
            raise ValueError("fallback_weekly_hours: valori negativi non ammessi")
