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

## Passo 3 (M03, M05, M08)

| # | Scelta | Alternative | Motivo |
|---|--------|-------------|--------|
| P3-1 | `POST /api/modules/{id}/run` usa `make_runner` direttamente (non `scheduler.run_now`): esegue nel thread della richiesta, anche se lo scheduler non è avviato (test). | `scheduler.run_now` | Funziona senza scheduler sincronizzato; stesso codice del job. |
| P3-2 | Test dei moduli: fixture condivise in `modules/conftest.py` (`db`, `app_client`); le tabelle degli altri moduli si inseriscono nei test via `metadata.tables[...]`, senza import di codice altrui. | Fixture per modulo | Evita duplicazioni. |
| P3-3 | I `dp_*` non vengono ripuliti: ogni run aggiunge righe, si legge l'ultimo run con stato `ok` (`common/dp.latest_run_id`). Viste `*_latest` solo in migrazione (Postgres). | Cancellare i run vecchi | Più semplice; volumi minimi. |
| P3-4 | Campi numerici dei `dp_*` e `time_logs.hours` con `Numeric(asdecimal=False)` (float). | `Decimal` | Niente warning SQLite, meno conversioni. |
| P3-5 | M03: l'età dei lead per entrambi i tassi è quella dalla creazione (`created_at`); parametri `min_lead_age_days` (14) e `min_trial_age_days` (21). «Risolto» = prova, conversione o perdita; una conversione senza `trial_at` conta come prova. | Età dalla prova | Letterale 17.6. |
| P3-6 | M03: `lead_stale` con ultimo contatto (o creazione) di almeno `stale_days`, i più vecchi prima, massimo `stale_max_cards`; confidenza `media`, evidenza `regola`. | Soglia stretta (>) | Differenza irrilevante. |
| P3-7 | M05: serie = settimane dalla prima richiesta del segmento fino all'ultima settimana completa (esclusa quella in corso), con 0 per le settimane senza richieste; «settimane con dati» = lunghezza della serie. L'orizzonte parte dalla settimana in corso. | Solo settimane non vuote | Evita di ignorare i periodi senza domanda. |
| P3-8 | M05: moltiplicatore giornaliero = prodotto dei periodi sovrapposti (filtro per segmento o `NULL`), media sui 7 giorni. σ da log-rapporti a un passo (campione, ddof=1); minimo `min_sigma`. | Massimo dei periodi | Coerente con 17.6. |
| P3-9 | M05: `fallback_weekly_hours` (dict segmento → ore) è scritto da M05 stesso come righe con `status='fallback'` e q10=q50=q90; M08 le usa come stima senza intervallo. | M08 legge la config di M05 | Nessuna dipendenza tra moduli. |
| P3-10 | M08: «ore già fatte» dei contenuti = time_logs da lunedì a ieri (oggi escluso); giorni lavorativi = giorni con `h_max > 0`, contati da oggi a domenica. `Σ H` = somma di `min(h_soft, h_max)` dei giorni lavorativi. | Includere oggi | Il piano non cambia mentre si registra. |
| P3-11 | M08: lezioni di oggi = `scheduled` e `done` (non `cancelled`), ore contate una volta per lezione. Giorno di riposo con lezioni: preparazione e amministrazione calcolate, contenuti 0, avvisi `rest_day_lessons` e `overload`. | Solo `scheduled` | Il piano resta valido a lezione chiusa. |
| P3-12 | M08: guardrail = media giornaliera di 7 giorni (categorie in `non_work_categories` escluse: `rest`, `study_own`) maggiore della media di `h_soft` in ciascuna delle ultime `wellbeing_weeks` (3) settimane. | Solo giorni lavorativi | Letterale 17.6. |
| P3-13 | M08: capacità `C` usa `Σ h_soft` dei 7 giorni e amministrazione = `admin_hours_per_lesson_day` × giorni lavorativi; domanda `D` = somma dei quantili dei segmenti della settimana in corso (approssimazione). Senza M05 (spento, senza run o senza stime) nessuna card. | Somma esatta delle distribuzioni | Più semplice. |
| P3-14 | M08: `dp_capacity_plan` ha righe `lesson_teach`, `lesson_prep`, `admin_comms` e `content` (aggregato, non in tassonomia); nessuna riga «totale» (si somma). | Riga `total` | Evita doppi conteggi. |
| P3-15 | M08: categorie di tempo validate contro le tassonomie; se non ancora seminate da M02 si accettano codici ben formati. Archiviate: solo se esiste già un dato per quel giorno e categoria. | Rifiutare sempre | Primo avvio senza seed. |
| P3-16 | M08: `content_categories` e `non_work_categories` sono parametri di configurazione. `weeks_per_month` = 4,345 è costante. | Parametri | La formula è definita nello SPEC. |
| P3-17 | `Module.recommend(ctx)` implementato in M03 e M08 (non ancora chiamato: lo userà M12); gli oggetti `Recommendation` non vengono salvati in tabella. | Salvataggio subito | Compito di M12. |
| P3-18 | Le config dei moduli si leggono per duck typing (`ctx.config`): la classe caricata dal registry non coincide con quella importata normalmente. | `isinstance` | Evita falsi negativi. |

## Passo 4 (M09, M11, M12)

| # | Scelta | Alternative | Motivo |
|---|--------|-------------|--------|
| P4-1 | Le firme in `recommenders.py` non erano uniformi (`lead_stale(conn, cfg, now)`, `recommendations(plan, cfg)`): il meccanismo uniforme è `Module.recommend(ctx)`, già presente in M03 e M08. `Registry.import_recommenders(id)` restituisce `Module().recommend` per i moduli che dichiarano `recommenders` nel manifest. | Cambiare le firme | Diff più piccolo, nessuna modifica a M03/M08. |
| P4-2 | `RunContext` ha due campi opzionali, `registry` e `plane`, passati da `make_runner`: M12 ne ha bisogno per raccogliere i candidati. | Variabile globale | Nessuno stato globale (17.10). |
| P4-3 | I parametri `None` del Config Plane richiedono `JSONType` senza `none_as_null` (JSON `null` e non SQL NULL), altrimenti il seed viola il NOT NULL di `config_entries.value`. | Valore sentinella | Un parametro «non impostato» è `null`; widget `optional_number` per la UI. |
| P4-4 | M09: i vincoli di intervallo dei parametri opzionali stanno in `cross_validate` (non in `Param`), per non dipendere da `ge/le` su tipi `float \| None`. | `Param(min, max)` | Più sicuro con Pydantic. |
| P4-5 | M09: la soglia di riferimento per allerte e `blocking` è quella di permanenza. Si emette una sola allerta di livello (la più alta raggiunta) più `exit_reached` e `q90_over`. Blocking se livello ≥ 100%, soglia di uscita raggiunta o q90 > soglia. | Una card per livello | Meno rumore. |
| P4-6 | M09: finestra del bootstrap = `window_weeks` settimane complete prima di quella in corso, zeri inclusi; settimane restanti = giorni a fine anno / 7 (parte frazionaria pesata). Senza incassi nella finestra la proiezione è `insufficient`. Estimate: media, lo80 = q10, hi80 = q90, n = settimane con incassi. | Solo settimane non vuote | Non sovrastima gli incassi futuri. |
| P4-7 | M09: `status` del prodotto-dato = `insufficient` solo se mancano coefficiente o aliquote; la proiezione ha uno stato proprio. `GET /projection` calcola al momento, `GET /snapshot` legge l'ultimo run. | Un solo stato | Serve a mostrare la card «dato mancante». |
| P4-8 | M11: Brier con `min_decisions_for_brier` (default 1); le voci create dal feedback non hanno probabilità e restano fuori. `record_feedback_decision` esiste in M11, ma M12 inserisce in `decisions` via SQL (nessun import). | M12 chiama M11 via HTTP | Più semplice, stessa tabella. |
| P4-9 | M12: aggiunta la colonna `status_at` a `recommendations` (non in 17.5.1) per calcolare il periodo di silenzio. Indice univoco parziale su `dedup_key` per le card `new`. | Usare `decisions.created_at` | Più diretto e robusto. |
| P4-10 | M12: `GET /briefing` ricalcola i candidati e aggiorna le card (una sola card `new` per `dedup_key`); quelle non più proposte passano a `expired`. Il job delle 05:45 fa lo stesso. | Solo lettura dal job | Il briefing riflette i dati del momento. |
| P4-11 | M12: sono allarmi i tipi in `alert_kinds` (default `fiscal_alert`, `overload`), «dato mancante» i tipi che finiscono con `_missing`; tutto il resto sono azioni. Gli allarmi non contano nelle 3 azioni; una card `blocking` fra le azioni sta in cima. | Un solo elenco | Struttura del briefing in 11.5. |
| P4-12 | M12: le card eseguite non ricompaiono per `accepted_dedup_days` (7, regola di deduplicazione 11.3); rifiutate o ignorate per `cooldown_days` (14, visibili dal giorno 14). I candidati senza `dedup_key` univoco nella stessa raccolta: vince il più alto (blocking, punteggio). | Solo ignorate | Letterale 11.3 e 17.6. |
| P4-13 | M12: `time_log_missing` (nessuna ora registrata ieri) e `lessons_missing` (nessuna lezione, di qualunque stato, negli ultimi `lessons_window_days` = 14) con `dedup_key` fissa, così il silenzio dura 14 giorni. Richiedono M08 / M02 attivi. | Chiave con la data | Altrimenti il silenzio dura un giorno. |
| P4-14 | M12: `today` = ultimo snapshot di `dp_capacity_plan` (con `plan_on`, può essere di un giorno precedente); `None` se M08 è spento o non ha mai girato. | Calcolarlo al momento | M12 non importa codice di M08. |
| P4-15 | Un recommender che solleva un'eccezione viene saltato e registrato nel log; i moduli con `health = errore` non vengono interrogati. | Fermare il briefing | Degrado controllato (principio 6). |

## Passo 5a (frontend, infrastruttura)

| # | Scelta | Alternative | Motivo |
|---|--------|-------------|--------|
| P5a-1 | Tailwind v4 con `@tailwindcss/vite` (dipendenza in più, fuori da 17.10). | Tailwind v3 + postcss + autoprefixer (due dipendenze in più) | Meno pacchetti; `dark:` segue già `prefers-color-scheme`. |
| P5a-2 | Altre devDependencies minime: `@vitejs/plugin-react`, `@types/react`, `@types/react-dom`, `jsdom`, `@testing-library/{react,dom,user-event}`. React 18.3. | Test senza DOM | Necessarie per Vite e per testare ConfigForm. Versioni bloccate da package-lock. |
| P5a-3 | Le risposte di config e moduli sono dict liberi in OpenAPI: lettura difensiva in `api/shape.ts` e `api/configSchema.ts`, verificata sul codice del backend. I corpi delle richieste usano i tipi di `schema.d.ts`. | Tipi scritti a mano | Vieta 17.7; passare ai tipi generati se il backend dichiara `response_model`. |
| P5a-4 | Il montaggio statico esiste già in `main.py` (`settings.static_dir`); aggiunta `SPAStaticFiles` (`core/static.py`) per il fallback a `index.html` sulle rotte del frontend. Build a mano con `npm run build`; proxy `/api` di Vite in sviluppo. | Catch-all `mount_spa` | Riusa il montaggio esistente, nessun cambio al Dockerfile. |
| P5a-5 | ConfigForm: un PUT per chiave modificata, in sequenza; motivo obbligatorio; casella di conferma per i parametri `dangerous` (campo `confirm`). Errori 422 sul campo. | Un solo salvataggio per modulo | L API accetta una chiave alla volta; il motivo alimenta lo storico. |
| P5a-6 | Mappe e liste con `widget=weekdays` hanno sette campi lun-dom (chiavi numeriche 0-6 mostrate come giorni); le altre mappe righe chiave/valore; le liste generiche testo separato da virgole. | Solo JSON grezzo | Copre h_soft_by_weekday in entrambe le forme. |
| P5a-7 | Inserimento rapido: `QuickIn.hours` è `dict[str, float]` (categoria→ore); categorie dalla tassonomia `time_category`. | Una sola cifra | 10.1 e 17.7: una cifra per categoria. |
| P5a-8 | Ripristino: `to_version` = `config_version` della riga di storico (dà il nuovo valore di quella modifica); «valore di fabbrica» = `to_default`. | Calcolare il valore nel client | Semantica di `ConfigPlane.value_at`. |
| P5a-9 | Menu solo da /api/modules (moduli accesi con `ui`), più «Impostazioni». Le rotte non note finiscono in una pagina segnaposto. | Menu fisso | Regola 17.4 punto 3. |
| P5a-10 | Schede di Impostazioni in stato locale, non nell URL. Nessun token API nel client. | Rotte annidate | Meno codice; se `security.py` richiede un token, aggiungere l header in `client.ts`. |
| P5a-11 | Spegnere un modulo mostra prima l'impatto a cascata (`dry_run=true`) nel confirm. | Confirm generico | Anteprima di 5.3 già offerta dal backend. |

## Passo 5b (frontend, pagine)

| # | Scelta | Alternative | Motivo |
|---|--------|-------------|--------|
| P5b-1 | Risposte senza modello in OpenAPI (piano M08, tassi M03, previsione M05, proiezione M09, calibrazione M11): `AutoView` generico che riconosce gli Estimate dalla forma `{n, mean|status}`. Colonne esplicite solo dove la forma è nota (M12, richieste e lezioni M02, decisioni M11). | Tipi scritti a mano | Vieta 17.7; da raffinare vedendo i `service.py`. |
| P5b-2 | Grafici: SVG interno `QuantileChart` (banda 80%, linea centrale, capacità tratteggiata); le serie si riconoscono dalla forma (settimana + q10/q50/q90 o Estimate, gruppo per segmento); se non riconosciute resta la tabella. | Libreria di grafici | Vincolo del passo: nessuna nuova libreria. |
| P5b-3 | Briefing con le 5 sezioni di 11.5: «Stato dei modelli» usa `health` del briefing più la calibrazione M11 (facoltativa); «Una domanda» è la prima voce di `missing`. | Endpoint dedicati | Il briefing già le restituisce. |
| P5b-4 | Il feedback invia sempre `note` (null se vuota) e dopo ogni scrittura si invalidano tutte le query. | Aggiornamento mirato | Poche query, codice più semplice. |
| P5b-5 | Chiusura lezione: le chiavi di `outcomes` sono gli `student_id`; l invio resta bloccato finché ogni partecipante ha un esito. | Esito di default «presente» | Evita chiusure involontarie. |
| P5b-6 | Richieste: il motivo (`decline_reason`) è obbligatorio per il rifiuto, non per l accettazione. | Motivo sempre richiesto | Il motivo serve a stimare i rifiuti. |
| P5b-7 | Lezioni: vista settimana lun-dom per giorno locale; `starts_at` inviato in ISO UTC dal campo datetime-local. | Orario senza fuso | Evita spostamenti di giorno. |
| P5b-8 | Import: ICS e CSV letti con FileReader o incollati e inviati nel body JSON; mappatura CSV come righe campo→colonna con anteprima (`dry_run`). | Upload multipart | L API accetta solo JSON. |
| P5b-9 | /oggi precompila il modulo di fine giornata da GET `time-logs` del giorno scelto; i valori restano visibili dopo il salvataggio. | Campi vuoti | Si vede cosa è registrato. |
| P5b-10 | Schede locali nelle pagine con più sezioni (Studenti), senza rotte annidate. | Sotto-rotte | Come P5a-10. |
