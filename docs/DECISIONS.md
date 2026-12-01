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
## M02 CRM (passo 2)

| # | Scelta | Alternative | Motivo |
|---|--------|-------------|--------|
| M02-1 | Chiave Fernet da `app.state.fernet` se presente, altrimenti da `Settings.fernet_key`; senza chiave le API con contatti rispondono 500 con messaggio chiaro. | Cifrare nel DB | Semplice e testabile (17.2). |
| M02-2 | Pseudonimo `P-` + 6 caratteri esadecimali, univoco (vincolo e retry). | Contatore progressivo | Non rivela l'ordine di arrivo. |
| M02-3 | Seed delle tassonomie alla prima chiamata API dopo l'avvio e nel job notturno; inserisce solo le voci mancanti, non tocca etichette o archiviazioni. | Hook di avvio nel kernel | Non modifica `main.py`. |
| M02-4 | Un codice archiviato resta valido solo se è già quello presente nel dato che si aggiorna; per i nuovi dati è rifiutato. | Mai accettato | Segue 5.7, punto 9. |
| M02-5 | Le lezioni da ICS hanno segmento e formato `da_definire` (fuori tassonomia), `incomplete=true`; si completano con PATCH e PUT dei partecipanti. | Segmento nullo | Le colonne sono NOT NULL. |
| M02-6 | ICS: ricorrenze (RRULE, RECURRENCE-ID), giornate intere ed eventi senza UID sono ignorati e contati in `skipped`; ora senza fuso = Europe/Rome; senza DTEND/DURATION 60 min; eventi già presenti non aggiornati. | Espandere le ricorrenze | Più semplice. |
| M02-7 | CSV pagamenti: delimitatore automatico (`;` o `,`), studente per pseudonimo, tutto o niente con elenco errori (o `dry_run`). Doppioni = stessa terna (studente, data, importo), contata come multiinsieme. | Import parziale | Reimport sicuro senza perdere pagamenti uguali nello stesso giorno. |
| M02-8 | Importi in API come numeri JSON con 2 decimali; calcoli interni in `Decimal`. | Stringhe | Più comodo per il frontend. |
| M02-9 | «Chiudi lezione» richiede l'esito di tutti; se sono tutti `cancelled` si rifiuta (usare «Annulla lezione»). Le ore contano per ogni lezione `done`, anche se tutti no-show. | Contare solo con almeno un presente | Letterale 17.6. |
| M02-10 | Nessun vincolo sul numero di partecipanti per formato (individuale/gruppo). | Vincolo su `individuale` | Le tassonomie sono dinamiche. |
| M02-11 | Evento lead `convert`: crea lo studente (stesso id della persona) e imposta `trial_at` se mancante; `lose` richiede un motivo valido. | Conversione manuale | Coerenza del funnel. |
| M02-12 | Consenso del tutore per minorenni registrato ma non bloccante. | Bloccare | Verrà ripreso con la privacy. |
| M02-13 | Settimana = lunedì in Europe/Rome; datetime naive letti dal DB = UTC. | Fuso del server | Coerente con 17.2. |
| M02-14 | Eccezioni del service mappate in 404/409/422; una transazione per richiesta HTTP. | Handler globali | Non modifica `main.py`. |
| M02-15 | File extra nel modulo (`schemas.py`, `lessons.py`, `imports.py`) per restare sotto ~300 righe. | Un solo `service.py` | Vincolo di 17.1. |
| M02-16 | Nuovi `core/security.py` e `common/timeutils.py` (previsti da 17.4). | — | Condivisi dai passi successivi. |
| M02-17 | `depends_on` e `provides` vuoti (M00 non è un modulo registrato; gli altri moduli leggono le tabelle di M02). Codici dei formati video in minuscolo (`tutorial`, `esame`...). | `dp.lesson_history` | 17.4: i moduli comunicano via tabelle M02. |
| M02-18 | Test dentro il modulo con `conftest.py` e `engine` SQLite propri; il `TestClient` usa `create_app` con il modulo reale. | Fixture condivise | I conftest di `backend/tests` non valgono qui. |
