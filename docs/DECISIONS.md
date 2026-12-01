# Decisioni

| # | Scelta | Alternative | Motivo |
|---|--------|-------------|--------|
| 1 | Test su SQLite in memoria; le tabelle core sono anche in `core/db.py` (MetaData) oltre che nella migrazione scritta a mano. Tipi JSON/UUID portabili. | Postgres nei test | Test veloci, nessun container; la migrazione resta la fonte per Postgres. |
| 2 | App avviata con factory: `uvicorn brain.main:create_app --factory`. | `app = create_app()` a livello di modulo | L'import non deve connettersi al DB (test). |
| 3 | Cartella `m02_crm`, id `M02_crm`: confronto senza distinzione maiuscole/minuscole. Router montato su `/api/<id>`. | Rinominare | 17.4 e 17.5.2 usano grafie diverse. |
| 4 | `feature_flag` del manifest è mappato su `module_state.enabled` (fonte di verità del flag). | Chiave in `config_entries` | Un solo posto; l'impatto a cascata sta nel registry. |
| 5 | `config_schema` opzionale nel manifest (moduli senza parametri). | Obbligatorio come in 17.5.2 | Più semplice per moduli finti e minimi. |
| 6 | Un `consumes` senza provider, o un `depends_on` inesistente, disabilita il modulo con motivo (5.3: auto-disabilitazione). Cicli, provides duplicati e tabelle in conflitto bloccano l'avvio. | Bloccare sempre | Segue 5.3. |
| 7 | Il grafo (cicli e cascata) usa solo `depends_on` e i provider dei `consumes`. `optional_deps` non crea archi. | Includere i soft | 5.3 definisce così gli archi. |
| 8 | Controllo semver tra provider e consumer non implementato. | Implementarlo ora | Nessun consumer versionato in v0.1. |
| 9 | `config_version` = contatore globale (max di `config_entries.version`), +1 a ogni modifica. Rollback per singola chiave (precedente, a una versione, al default). Niente rollback dell'intera configurazione. | Versione per chiave | Basta a ricostruire un run. |
| 10 | Parametri `sensitive` e secret store rinviati. Parametri `dangerous` richiedono `confirm=true` (409 altrimenti). | — | Nessuna integrazione in v0.1. |
| 11 | Vincoli min/max su `list[float]` validati sugli elementi (`item_min`/`item_max` nello schema). Vincoli incrociati: override di `cross_validate()`. | Solo vincoli Pydantic | Pydantic non applica `ge/le` alle liste. |
| 12 | Disabilitazione a runtime: i router restano montati ma rispondono 503 se il modulo è spento; lo scheduler salta i moduli spenti. | Smontare i router | Più semplice. |
| 13 | Ogni modulo espone la classe `Module` in `module.py` con `run(ctx: RunContext)`. `BackgroundScheduler` con 1 thread (una corsia). | AsyncIOScheduler | Job sincroni, CPU limitata. |
| 14 | Dipendenze con intervalli di versione, non pin esatti: generare il lock (`pip freeze`) al primo build. | Pin esatti | Evita versioni inesistenti. |
| 15 | Dockerfile solo backend, serve `static_dir` (`/app/static`) se esiste; il frontend arriverà in un passo successivo. | Multi-stage subito | Fuori da questo passo. |
| 14 | uv per ambiente, installazione e lock (`backend/uv.lock` committato); `--frozen` nel Dockerfile. | pip + `pip freeze` | Più veloce, build riproducibili. |
| 16 | `httpx2` al posto di `httpx` (solo dev) | `httpx`, ignorare il warning | Rimuove la deprecazione di Starlette nei test. |