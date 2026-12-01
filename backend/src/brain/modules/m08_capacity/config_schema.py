from brain.core.config_plane import ModuleConfig, Param


class CapacityConfig(ModuleConfig):
    h_max_by_weekday: list[float] = Param([8.0, 8.0, 8.0, 8.0, 8.0, 6.0, 0.0], min=0, max=14, unit="h",
        label="Ore massime per giorno (lun-dom)", group="Vincoli", widget="weekdays",
        help="Limite duro. 0 = giorno di riposo.")
    h_soft_by_weekday: list[float] = Param([6.0, 6.0, 6.0, 6.0, 6.0, 4.0, 0.0], min=0, max=14, unit="h",
        label="Ore consigliate per giorno (lun-dom)", group="Vincoli", widget="weekdays")
    prep_ratio: float = Param(0.5, min=0, max=3, unit="h per h", label="Preparazione per ora di lezione",
                              group="Lezioni")  # [IPOTESI]
    admin_hours_per_lesson_day: float = Param(0.25, min=0, max=2, unit="h", group="Lezioni",
                                              label="Amministrazione nei giorni con lezioni")
    videos_per_month: int = Param(4, min=0, max=30, label="Video al mese", group="Contenuti")
    hours_per_video: float = Param(6.0, min=0.5, max=40, unit="h", label="Ore medie per video",
                                   group="Contenuti")  # [IPOTESI]
    content_share: float = Param(0.3, min=0, max=0.8, label="Quota di ore di lavoro per i contenuti",
                                 group="Contenuti")  # [IPOTESI]
    content_categories: list[str] = Param(
        ["content_script", "content_record", "content_edit", "content_promo"],
        label="Categorie di tempo che contano come contenuti", group="Contenuti")
    non_work_categories: list[str] = Param(
        ["rest", "study_own"], label="Categorie escluse dalle ore di lavoro (guardrail)", group="Benessere")
    wellbeing_weeks: int = Param(3, min=1, max=8, unit="settimane", group="Benessere",
                                 label="Settimane consecutive sopra le ore consigliate prima dell'allerta")
    free_capacity_ratio: float = Param(0.6, min=0.1, max=1.0, group="Domanda e capacità",
                                       label="Domanda (q90) sotto questa quota della capacità = capacità libera")

    def cross_validate(self) -> None:
        if len(self.h_max_by_weekday) != 7 or len(self.h_soft_by_weekday) != 7:
            raise ValueError("Servono 7 valori (lun-dom)")
        if any(s > m for s, m in zip(self.h_soft_by_weekday, self.h_max_by_weekday)):
            raise ValueError("Le ore consigliate non possono superare le ore massime")
