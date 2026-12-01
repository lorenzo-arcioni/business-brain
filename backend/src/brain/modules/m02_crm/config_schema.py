from brain.core.config_plane import ModuleConfig, Param


class CrmConfig(ModuleConfig):
    charge_no_show: bool = Param(
        False, label="Addebita le lezioni a cui lo studente non si presenta", group="Lezioni",
        help="Se attivo, i no-show entrano nel dovuto della lezione.")
    request_expiry_days: int = Param(
        14, min=1, max=365, unit="giorni", label="Scadenza delle richieste aperte", group="Richieste",
        help="Le richieste ancora aperte dopo questo periodo passano a «scaduta».")
