from brain.core.config_plane import ModuleConfig, Param


class FiscalConfig(ModuleConfig):
    stay_threshold_eur: float = Param(85000.0, min=1, max=10_000_000, unit="€", group="Soglie",
        label="Soglia di permanenza (ricavi incassati)",
        help="Valore di riferimento da confermare con il commercialista. [IPOTESI]")
    exit_threshold_eur: float = Param(100000.0, min=1, max=10_000_000, unit="€", group="Soglie",
        label="Soglia di uscita immediata", help="Da confermare con il commercialista. [IPOTESI]")
    profitability_coefficient: float | None = Param(None, group="Aliquote", widget="optional_number",
        label="Coefficiente di redditività (0-1)", help="Non impostato finché non lo confermi col commercialista.")
    tax_rate: float | None = Param(None, group="Aliquote", widget="optional_number",
        label="Aliquota imposta sostitutiva (0-1)", help="Non impostata finché non la confermi.")
    contribution_rate: float | None = Param(None, group="Aliquote", widget="optional_number",
        label="Aliquota contributi (0-1)", help="Non impostata finché non la confermi.")
    alert_levels: list[float] = Param([0.7, 0.9, 1.0], min=0.01, max=2.0, group="Allerte",
        label="Livelli di allerta (quota della soglia di permanenza)")
    bootstrap_n: int = Param(5000, min=100, max=100000, group="Proiezione", label="Estrazioni del bootstrap")
    window_weeks: int = Param(8, min=2, max=52, unit="settimane", group="Proiezione",
        label="Settimane di incassi usate per la proiezione")
    seed: int = Param(42, min=0, max=2147483647, group="Proiezione", label="Seme del generatore casuale")

    def cross_validate(self) -> None:
        if self.exit_threshold_eur < self.stay_threshold_eur:
            raise ValueError("La soglia di uscita non può essere inferiore a quella di permanenza")
        c = self.profitability_coefficient
        if c is not None and not 0 < c <= 1:
            raise ValueError("Il coefficiente di redditività deve stare in (0, 1]")
        for name in ("tax_rate", "contribution_rate"):
            v = getattr(self, name)
            if v is not None and not 0 <= v <= 1:
                raise ValueError(f"{name}: valore fuori dall'intervallo [0, 1]")
        if not self.alert_levels or self.alert_levels != sorted(self.alert_levels):
            raise ValueError("I livelli di allerta devono essere almeno uno e in ordine crescente")
