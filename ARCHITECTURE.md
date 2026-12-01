# Business Brain: architettura

Strumento personale per gestire un'attività di lezioni private e contenuti video: CRM, funnel dei lead, previsione della domanda, capacità di lavoro, tracker fiscale, diario delle decisioni e raccomandazioni giornaliere.
Interfaccia e messaggi sono in italiano. Il codice e i nomi dei campi sono in inglese.

## Stack

- **Backend**: Python 3.12, FastAPI, SQLAlchemy Core (tabelle `Table`, non ORM), PostgreSQL 16, Alembic, APScheduler, `cryptography` (Fernet), numpy, icalendar, PyYAML, pydantic-settings. Dipendenze gestite con `uv`.
- **Frontend**: React, TypeScript, Vite, TanStack Query, react-router, Tailwind, Vitest. Nessuna libreria di grafici (SVG interno).
- **Deploy**: Docker Compose con due servizi, `db` e `app`. Il frontend non ha un container: si compila in `frontend/dist`, che il compose monta in sola lettura su `/app/static` e il backend serve (`SPAStaticFiles`). All'avvio il container esegue `alembic upgrade head` e poi uvicorn.

## Struttura

```
backend/src/brain/
  main.py            create_app(): registry, config plane, scheduler, router dei moduli, static
  core/              db.py (tabelle di sistema, Settings), security.py (Fernet),
                     config_plane.py (parametri versionati, API /api/config),
                     registry.py (manifest, ordine, cascata, API /api/modules), runs.py (POST run),
                     scheduler.py (APScheduler, make_runner, RunContext), static.py
  common/            dp.py (accesso ai data product), stats.py, timeutils.py, types.py (Estimate, Recommendation)
  modules/mNN_nome/  un modulo per cartella (vedi sotto)
frontend/src/
  api/               client tipizzato (schema.d.ts generato), queries.ts (useGet/useSend), records.ts, shape.ts
  components/        Card, DataTable, Tabs, Async, AutoView, EstimateBadge, QuantileChart, ...
  features/<area>/   una cartella per pagina (briefing, today, crm, funnel, demand, fiscal, journal, settings)
scripts/             step*.sh (generatori di file), ctx.sh (contesto per Claude)
backend/scripts/     seed_demo.py (dati di prova)
docs/DECISIONS.md    registro delle scelte (tabella: id, scelta, alternative, motivo)
```

## Moduli

| Modulo | Ruolo |
|--------|-------|
| M02_crm | Fonte dei dati: tassonomie, persone, lead, studenti, lezioni, richieste, video, fatture, pagamenti, import ICS e CSV |
| M03_funnel | Tassi lead→prova e prova→pagante (Beta-Binomiale), lead fermi |
| M05_demand | Previsione ore richieste per settimana e segmento (EWMA × stagionalità) |
| M08_capacity | Registro ore, piano del giorno, capacità settimanale, guardrail di benessere |
| M09_fiscal | Incassi per cassa, accantonamento, proiezione bootstrap a fine anno, allerte sulle soglie |
| M11_journal | Decisioni, esiti, punteggio di Brier |
| M12_recommender | Ranking e deduplica delle card, feedback, briefing |

File tipici di un modulo: `module.yaml` (manifest), `config_schema.py` (parametri), `models.py` (tabelle), `service.py` (logica), `router.py` (API), `module.py` (classe `Module`), `recommenders.py` (card prodotte), `tests/`. M02 aggiunge `lessons.py`, `imports.py`, `schemas.py`.

## Manifest e ciclo di vita dei moduli

Ogni cartella `mNN_nome/` ha un `module.yaml` (validato da `Manifest`, campi extra vietati):
`id` (`M\d{2}_[a-z0-9_]+`, uguale al nome cartella), `name`, `version` (x.y.z), `layer`
(`ingest|model|decision|ui`), `depends_on`, `optional_deps`, `consumes`, `provides`, `tables_owned`,
`schedule`, `feature_flag`, `degraded_mode`, `recommenders`, `config_schema`, `ui` (`route`, `label`, `order`).

- **Controlli all'avvio** (`Registry.load`): id uguale alla cartella, nessun prodotto-dati fornito da due moduli, nessuna tabella posseduta da due moduli, nessun ciclo. Un errore interrompe l'avvio.
- **Ordine**: ordinamento topologico su `depends_on` e su `consumes`→`provides`.
- **Cascata**: un modulo è attivo solo se il suo flag è acceso e tutte le sue dipendenze sono attive. Una dipendenza o un prodotto-dati mancante lo disattiva con un motivo. Lo stato è in `module_state`.
- **Esecuzione** (`make_runner`): crea un `model_runs` con stato `running`, legge lo `snapshot` della configurazione, chiama `Module().run(RunContext)`, poi registra `ok` o `error` (con `summary`), aggiorna `last_run_at` e `health`. Gli errori non fermano lo scheduler.
- **Schedule**: `manual`, `daily HH:MM` o cron a 5 campi, fuso `TZ`. Un solo thread: un job alla volta.
- **Recommender**: se il manifest li dichiara, `Module().recommend(ctx)` produce le `Recommendation`.
- **Menu del frontend**: `GET /api/modules` restituisce `modules` e `menu` (voci `ui` dei moduli attivi, ordinate per `order`).

## Configurazione (config plane)

- Ogni modulo dichiara in `config_schema.py` una sola sottoclasse di `ModuleConfig` con campi `Param(default, min, max, unit, label, group, help, sensitive, dangerous, widget)`. Per le liste `min`/`max` valgono per gli elementi. Vincoli incrociati in `cross_validate()` (solleva `ValueError`).
- Le chiavi sono `MODULE_ID.campo` (es. `M09_fiscal.tax_rate`). I valori sono in `config_entries` (con `version`), lo storico in `config_history`. La `config_version` globale è il massimo delle versioni e ogni modifica la incrementa.
- `seed()` inserisce solo i default mancanti. I default `None` sono salvati come JSON null.
- `snapshot(module_id)` restituisce la configurazione validata, letta una volta a inizio run. Ogni run registra la `config_version` usata.
- `set()` valida l'intero schema con il nuovo valore; se il valore non cambia non crea versioni. I parametri `dangerous` richiedono `confirm=true` (409 altrimenti).
- Rollback: all'ultimo valore precedente, a una versione, o al default.
- I valori `[IPOTESI]` nelle etichette vanno confermati (soprattutto quelli fiscali).

## Regole di progetto

1. **Isolamento**: un modulo non importa il codice di un altro. Legge le sue tabelle solo via SQL sul `metadata` condiviso, con `get_table("nome")`. Esempio: M12 inserisce in `decisions` (M11) senza importare M11.
2. **Data product (`dp_*`)**: le tabelle calcolate dai moduli (`dp_funnel_rates`, `dp_demand_forecast`, `dp_capacity_plan`, `dp_fiscal_projection`) hanno una colonna `run_id`. Si legge l'ultimo run riuscito con `latest_run_id(conn, module_id)`.
3. **Incertezza esplicita**: le stime sono oggetti `Estimate {mean, lo80, hi80, n, status}`. Se i dati non bastano, lo `status` è `insufficient` e non si inventano numeri.
4. **Raccomandazioni**: i moduli producono `Recommendation` (titolo, azione, valore atteso, sforzo, confidenza, `dedup_key`, `blocking`). M12 le ordina, deduplica, applica i tempi di silenzio dopo rifiuti e le espone nel briefing.
5. **Moduli spegnibili**: un modulo disattivato risponde 503 sulle sue rotte (`_require_enabled`). Chi legge dati di un modulo spento deve gestire `None`.
6. **Denaro**: `Decimal` con due decimali nel backend (`dec()`), `float` solo in uscita JSON.
7. **Tempo**: timestamp in UTC (`utc_now`, `as_utc`), fuso locale `Europe/Rome` per giorni e settimane. Le settimane iniziano di lunedì (`monday_of`).
8. **Privacy**: nome, telefono ed email sono cifrati con Fernet (`*_enc`). Nelle liste compare solo lo pseudonimo `P-XXXXXX`. Se `FERNET_KEY` cambia, i dati cifrati diventano illeggibili.
9. **Errori API**: `NotFound`→404, `Conflict`→409, `Invalid`→422, `CryptoError`→500.
10. **Tassonomie**: tabella `taxonomies (kind, code)`, seminate alla prima chiamata a M02. I codici archiviati restano validi solo dove già presenti. `da_definire` è il segnaposto delle lezioni importate da ICS.

## API

- Rotte dei moduli sotto `/api/{module_id}/...` (es. `/api/M02_crm/lessons`).
- Parametri di data nelle liste: `from` e `to` (alias di `date_from`/`date_to`).
- `POST /api/modules/{module_id}/run`: esegue subito il job (sincrono) e restituisce `run_id`, `status`, `started_at`, `finished_at`, `config_version`, `summary`. Con errore nel job risponde comunque 200 con `status: "error"` e `summary.error`. 404 se il modulo non esiste o non ha job, 503 se disattivato.
- `GET /api/modules`: elenco moduli con stato, salute, ultimo run e menu.
- `POST /api/modules/{id}/enable|disable?dry_run=true`: attiva o disattiva; con `dry_run` mostra l'impatto a cascata.
- Configurazione: `GET /api/config` (valori e versione), `GET /api/config/schema`, `GET /api/config/history`, `PUT /api/config/{key}` (`value`, `reason`, `confirm`), `POST /api/config/rollback`.
- Lead in M02: `POST /leads`, `POST /leads/{id}/events` (`contact|trial|convert|lose`).
- Lo schema TypeScript `schema.d.ts` si genera dal backend acceso con `make gen-api`. Non si modifica a mano.

## Frontend

- `useGet(path, {params, query})` e `useSend(method, path)`: dopo ogni scrittura invalidano tutte le query.
- Le risposte con forma nota usano colonne esplicite. Quelle senza modello OpenAPI passano da `AutoView`, che riconosce gli `Estimate` dalla forma `{n, mean|status}`.
- Le serie settimanali con intervallo vengono riconosciute da `detectSeries` e disegnate da `QuantileChart`.
- Ogni pagina con più sezioni usa schede locali (`Tabs`), senza rotte annidate.
- Le pagine sono state generate con script `scripts/step*.sh`. L'helper `w` salta i file esistenti: per sovrascrivere serve `FORCE=1`.

## Comandi

```bash
make up                # docker compose up -d --build
make down
make test              # pytest nel container
make gen-api           # rigenera frontend/src/api/schema.d.ts (backend acceso)
make front-build       # compila il frontend in frontend/dist
cd frontend && npm test && npm run build     # test e type-check del frontend
docker compose exec -T app python - < backend/scripts/seed_demo.py   # dati di prova (solo DB di prova)
scripts/ctx.sh map     # CONTEXT_MAP.md per Claude
scripts/ctx.sh pack <pattern>...             # context_pack.txt con i file richiesti
```

## Ambiente (`.env`)

`POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_DB`, `FERNET_KEY` (44 caratteri, base64 url-safe), `TZ`.
Dopo ogni modifica al `.env` serve `docker compose up -d` (un `restart` non lo rilegge).

## Punti noti e debiti

- Il frontend non ha ancora pagine per creare lead e registrare i loro eventi (l'API esiste) né per i video: il funnel si popola per ora solo col seed.
- Coefficiente di redditività e aliquote fiscali sono `None` finché non confermati: l'accantonamento resta non calcolato.
- Strumento di pianificazione, non consulenza fiscale.
- **[DA VERIFICARE]** Contenuto dei `module.yaml` e di `m12_recommender/collect.py` (come si raccolgono le card dai moduli).

## Come lavorare con Claude su questo progetto

1. Incolla `CONTEXT_MAP.md` e questo file.
2. Descrivi la modifica. Claude indicherà i file necessari.
3. Genera il pacchetto con `scripts/ctx.sh pack <pattern>` e incollalo.
4. Le modifiche arrivano come diff minimi o come script `step*.sh`. Prima di applicarle, fai un commit.