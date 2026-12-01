from brain.core.config_plane import ModuleConfig, Param


class FunnelConfig(ModuleConfig):
    prior_trial_a: float = Param(2.0, min=0.1, max=1000, label="Prior contatto → prova (a)", group="Prior",
                                 help="Beta(a, b): a/(a+b) = tasso atteso. [IPOTESI]")
    prior_trial_b: float = Param(8.0, min=0.1, max=1000, label="Prior contatto → prova (b)", group="Prior")
    prior_paying_a: float = Param(5.0, min=0.1, max=1000, label="Prior prova → pagante (a)", group="Prior")
    prior_paying_b: float = Param(5.0, min=0.1, max=1000, label="Prior prova → pagante (b)", group="Prior")
    min_trials: int = Param(10, min=1, max=1000, label="Prove minime per mostrare un tasso", group="Soglie")
    min_lead_age_days: int = Param(14, min=0, max=365, unit="giorni", group="Soglie",
                                   label="Età minima di un lead per contarlo nel tasso contatto → prova")
    min_trial_age_days: int = Param(21, min=0, max=365, unit="giorni", group="Soglie",
                                    label="Età minima di un lead per contarlo nel tasso prova → pagante")
    stale_days: int = Param(5, min=1, max=90, unit="giorni", label="Giorni senza contatto per un lead fermo",
                            group="Lead fermi")
    stale_max_cards: int = Param(3, min=1, max=10, label="Massimo di card «lead fermo»", group="Lead fermi")
