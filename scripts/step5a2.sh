#!/usr/bin/env bash
# Passo 5a (2/2): layout, inserimento rapido, impostazioni, rotte, servizio statico, decisioni.
set -euo pipefail
cd "$(dirname "$0")/.."
w() { local f="$1"; if [[ -e "$f" && "${FORCE:-0}" != 1 ]]; then echo "SALTATO (esiste): $f"; cat >/dev/null; return; fi; mkdir -p "$(dirname "$f")"; cat >"$f"; echo "scritto: $f"; }

w frontend/src/App.tsx <<'EOF'
import { Route, Routes } from 'react-router-dom'
import { Layout } from './features/shell/Layout'
import { PLACEHOLDERS, PlaceholderPage } from './features/placeholders'
import { SettingsPage } from './features/settings/SettingsPage'

export function App() {
  return (
    <Routes>
      <Route element={<Layout />}>
        {Object.keys(PLACEHOLDERS).map((path) => (
          <Route key={path} path={path} element={<PlaceholderPage path={path} />} />
        ))}
        <Route path="/impostazioni" element={<SettingsPage />} />
        <Route path="*" element={<PlaceholderPage path="*" />} />
      </Route>
    </Routes>
  )
}
EOF

w frontend/src/features/placeholders.tsx <<'EOF'
// Pagine segnaposto: le riempie il passo 5b. Spiegano già cosa registrare (12.2).
import { Link } from 'react-router-dom'
import { Card } from '../components/Card'
import { EmptyState } from '../components/EmptyState'

export const PLACEHOLDERS: Record<string, { title: string; what: string }> = {
  '/': { title: 'Briefing', what: 'Il briefing mostra le ore di oggi, le 3 azioni, gli allarmi e i dati mancanti. Per alimentarlo registra le ore di ieri con «+ Ore», inserisci lead, lezioni e pagamenti.' },
  '/oggi': { title: 'Oggi', what: 'Piano ore del giorno e modulo di fine giornata. Per vederlo serve almeno qualche giorno di ore registrate con «+ Ore» e le lezioni in calendario.' },
  '/studenti': { title: 'Studenti', what: 'Studenti, lezioni, richieste, pagamenti e fatture. Inizia registrando le persone, poi gli studenti e le lezioni svolte.' },
  '/lead': { title: 'Lead e funnel', what: 'Tassi per fonte con intervallo. Registra i lead con la fonte e i loro eventi (contatto, prova, iscrizione).' },
  '/domanda': { title: 'Domanda e capacità', what: 'Previsione a 8 settimane contro la capacità. Servono lezioni passate (anche importate da calendario) e le ore registrate.' },
  '/fisco': { title: 'Fisco', what: 'Incassato, accantonamento, proiezione e soglie. Registra i pagamenti e verifica coefficiente e aliquote in Impostazioni.' },
  '/journal': { title: 'Journal', what: 'Decisioni, esiti e calibrazione (Brier). Registra le decisioni con una probabilità prevista e la data di verifica.' },
}

export function PlaceholderPage({ path }: { path: string }) {
  const p = PLACEHOLDERS[path]
  return (
    <Card title={p?.title ?? 'Pagina non trovata'}>
      <EmptyState title={p ? 'Pagina in arrivo' : 'Questa pagina non esiste'} action={<Link className="text-indigo-600 underline dark:text-indigo-400" to="/impostazioni">Vai alle impostazioni</Link>}>
        {p?.what ?? 'Usa il menu per tornare a una pagina esistente.'}
      </EmptyState>
    </Card>
  )
}
EOF

w frontend/src/features/shell/Layout.tsx <<'EOF'
import { NavLink, Outlet } from 'react-router-dom'
import { useModules } from '../../api/hooks'
import { QuickLog } from './QuickLog'

const link = ({ isActive }: { isActive: boolean }) =>
  `whitespace-nowrap rounded-md px-2 py-1 text-sm ${isActive ? 'bg-indigo-600 text-white' : 'hover:bg-slate-200 dark:hover:bg-slate-700'}`

export function Layout() {
  const { data, error } = useModules()
  const items = (data ?? [])
    .flatMap((m) => (m.enabled && m.ui ? [{ ...m.ui, id: m.id }] : []))
    .sort((a, b) => a.order - b.order)
  return (
    <div className="min-h-screen bg-slate-50 text-slate-900 dark:bg-slate-900 dark:text-slate-100">
      <header className="sticky top-0 z-20 border-b border-slate-200 bg-white/90 backdrop-blur dark:border-slate-700 dark:bg-slate-900/90">
        <div className="mx-auto flex max-w-6xl items-center gap-3 px-3 py-2">
          <span className="font-semibold">Business Brain</span>
          <nav aria-label="Menu principale" className="flex flex-1 gap-1 overflow-x-auto">
            {items.map((i) => (
              <NavLink key={i.id} to={i.route} end={i.route === '/'} className={link}>{i.label}</NavLink>
            ))}
            <NavLink to="/impostazioni" className={link}>Impostazioni</NavLink>
          </nav>
          {error && <span className="text-xs text-red-600 dark:text-red-400" title={error.message}>menu non disponibile</span>}
          <QuickLog />
        </div>
      </header>
      <main className="mx-auto max-w-6xl space-y-4 p-3 sm:p-6">
        <Outlet />
      </main>
    </div>
  )
}
EOF

w frontend/src/features/shell/QuickLog.tsx <<'EOF'
// Inserimento rapido ore (M08): una cifra per categoria + energia. Upsert giorno+categoria lato backend.
import { useState } from 'react'
import { useMutation, useQueryClient } from '@tanstack/react-query'
import { call, type Schemas } from '../../api/client'
import { useTaxonomies } from '../../api/hooks'
import { btnCls, btnPrimary, inputCls } from '../../components/ui'

const today = () => new Date(Date.now() - new Date().getTimezoneOffset() * 60000).toISOString().slice(0, 10)

export function QuickLog() {
  const qc = useQueryClient()
  const cats = useTaxonomies('time_category')
  const [open, setOpen] = useState(false)
  const [day, setDay] = useState(today())
  const [hours, setHours] = useState<Record<string, string>>({})
  const [energy, setEnergy] = useState('')
  const [note, setNote] = useState('')
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null)

  const save = useMutation({
    mutationFn: (body: Schemas['QuickIn']) => call('POST', '/api/M08_capacity/time-logs/quick', { body }),
    onSuccess: () => {
      setMsg({ ok: true, text: 'Ore salvate.' })
      setHours({})
      void qc.invalidateQueries()
    },
    onError: (e: Error) => setMsg({ ok: false, text: e.message }),
  })

  function submit(ev: React.FormEvent) {
    ev.preventDefault()
    const entries = Object.entries(hours).filter(([, v]) => v.trim() !== '')
    const parsed = entries.map(([k, v]) => [k, Number(v.replace(',', '.'))] as const)
    if (parsed.length === 0) return setMsg({ ok: false, text: 'Inserisci almeno una cifra.' })
    if (parsed.some(([, n]) => !Number.isFinite(n) || n < 0)) return setMsg({ ok: false, text: 'Le ore devono essere numeri non negativi.' })
    // QuickIn non ha un campo categoria: `hours` è la mappa categoria → ore (verificare con schema.d.ts).
    const body = { log_on: day, hours: Object.fromEntries(parsed), energy: energy ? Number(energy) : null, note: note || null } as unknown as Schemas['QuickIn']
    setMsg(null)
    save.mutate(body)
  }

  return (
    <div className="relative">
      <button type="button" className={btnPrimary} aria-expanded={open} onClick={() => setOpen(!open)}>+ Ore</button>
      {open && (
        <form onSubmit={submit} className="absolute right-0 top-full mt-2 w-[min(92vw,24rem)] space-y-2 rounded-lg border border-slate-200 bg-white p-3 shadow-lg dark:border-slate-700 dark:bg-slate-800" aria-label="Inserimento rapido ore">
          <label className="block text-sm">Giorno<input type="date" className={inputCls} value={day} onChange={(e) => setDay(e.target.value)} /></label>
          {cats.isLoading && <p className="text-sm">Caricamento categorie…</p>}
          {cats.isError && <p role="alert" className="text-sm text-red-600 dark:text-red-400">{cats.error.message}</p>}
          {cats.data?.length === 0 && <p className="text-sm">Nessuna categoria di tempo: controlla le tassonomie.</p>}
          <div className="grid max-h-64 grid-cols-2 gap-2 overflow-y-auto">
            {cats.data?.map((c) => (
              <label key={c.code} className="text-xs">{c.label}
                <input type="number" step="0.25" min="0" className={inputCls} value={hours[c.code] ?? ''}
                  onChange={(e) => setHours({ ...hours, [c.code]: e.target.value })} />
              </label>
            ))}
          </div>
          <label className="block text-sm">Energia (1-5)
            <select className={inputCls} value={energy} onChange={(e) => setEnergy(e.target.value)}>
              <option value="">non indicata</option>
              {[1, 2, 3, 4, 5].map((n) => <option key={n} value={n}>{n}</option>)}
            </select>
          </label>
          <label className="block text-sm">Nota<input className={inputCls} value={note} onChange={(e) => setNote(e.target.value)} /></label>
          {msg && <p role={msg.ok ? 'status' : 'alert'} className={`text-sm ${msg.ok ? '' : 'text-red-600 dark:text-red-400'}`}>{msg.text}</p>}
          <div className="flex gap-2">
            <button type="submit" className={btnPrimary} disabled={save.isPending}>Salva</button>
            <button type="button" className={btnCls} onClick={() => setOpen(false)}>Chiudi</button>
          </div>
        </form>
      )}
    </div>
  )
}
EOF

w frontend/src/features/settings/SettingsPage.tsx <<'EOF'
import { useState } from 'react'
import { Card } from '../../components/Card'
import { EmptyState } from '../../components/EmptyState'
import { HistoryTab } from './HistoryTab'
import { ModulesTab } from './ModulesTab'
import { ParamsTab } from './ParamsTab'

const TABS = [
  ['params', 'Parametri'],
  ['modules', 'Moduli'],
  ['history', 'Storico'],
  ['taxonomies', 'Tassonomie'],
  ['import', 'Import'],
] as const
type Tab = (typeof TABS)[number][0]

export function SettingsPage() {
  const [tab, setTab] = useState<Tab>('params')
  return (
    <div className="space-y-4">
      <h1 className="text-xl font-semibold">Impostazioni</h1>
      <div role="tablist" className="flex gap-1 overflow-x-auto">
        {TABS.map(([id, label]) => (
          <button key={id} role="tab" aria-selected={tab === id} onClick={() => setTab(id)}
            className={`whitespace-nowrap rounded-md px-3 py-1 text-sm ${tab === id ? 'bg-indigo-600 text-white' : 'hover:bg-slate-200 dark:hover:bg-slate-700'}`}>
            {label}
          </button>
        ))}
      </div>
      {tab === 'params' && <ParamsTab />}
      {tab === 'modules' && <ModulesTab />}
      {tab === 'history' && <HistoryTab />}
      {tab === 'taxonomies' && (
        <Card><EmptyState title="Tassonomie: in arrivo">Segmenti, formati, fonti e categorie di tempo sono precaricati. La modifica da interfaccia arriva nel prossimo passo (per ora via API /api/M02_crm/taxonomies).</EmptyState></Card>
      )}
      {tab === 'import' && (
        <Card><EmptyState title="Import ICS e CSV: in arrivo">Calendario lezioni (ICS) e incassi (CSV) si importano per ora via API (/api/M02_crm/import/ics e /import/payments-csv).</EmptyState></Card>
      )}
    </div>
  )
}
EOF

w frontend/src/features/settings/ParamsTab.tsx <<'EOF'
import { useConfigSchema, useConfigValues, useModules, useSaveConfig } from '../../api/hooks'
import type { FieldDef } from '../../api/configSchema'
import { Card } from '../../components/Card'
import { ConfigForm } from '../../components/ConfigForm'
import { EmptyState } from '../../components/EmptyState'
import { ErrorLine } from '../../components/ui'

export function ParamsTab() {
  const schema = useConfigSchema()
  const values = useConfigValues()
  const modules = useModules()
  const save = useSaveConfig()
  if (schema.isLoading || values.isLoading) return <p>Caricamento…</p>
  if (schema.error || values.error) return <ErrorLine error={schema.error ?? values.error} />
  const fields = schema.data ?? []
  if (fields.length === 0)
    return <EmptyState title="Nessun parametro configurabile">GET /api/config/schema non ha restituito parametri: controlla che almeno un modulo sia abilitato.</EmptyState>
  const byModule = fields.reduce<Record<string, FieldDef[]>>((acc, f) => {
    ;(acc[f.module] ??= []).push(f)
    return acc
  }, {})
  const nameOf = (id: string) => modules.data?.find((m) => m.id === id)?.name ?? (id || 'Generale')
  return (
    <div className="space-y-4">
      {Object.entries(byModule).map(([id, fs]) => (
        <Card key={id} title={`${nameOf(id)}${id ? ` (${id})` : ''}`}>
          <ConfigForm
            fields={fs}
            values={values.data ?? {}}
            onSave={(key, value, reason, confirm) => save.mutateAsync({ key, value, reason, confirm })}
          />
        </Card>
      ))}
    </div>
  )
}
EOF

w frontend/src/features/settings/ModulesTab.tsx <<'EOF'
import { useState } from 'react'
import { useModules, useRunModule, useToggleModule } from '../../api/hooks'
import type { ModuleInfo } from '../../api/shape'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { btnCls, ErrorLine } from '../../components/ui'

const healthCls: Record<string, string> = {
  ok: 'bg-green-100 text-green-800 dark:bg-green-900 dark:text-green-200',
  degradato: 'bg-amber-100 text-amber-800 dark:bg-amber-900 dark:text-amber-200',
  errore: 'bg-red-100 text-red-800 dark:bg-red-900 dark:text-red-200',
}

export function ModulesTab() {
  const { data, isLoading, error } = useModules()
  const run = useRunModule()
  const toggle = useToggleModule()
  const [msg, setMsg] = useState('')
  const busy = (id: string) => (run.isPending && run.variables === id) || (toggle.isPending && toggle.variables?.id === id)

  function onRun(m: ModuleInfo) {
    setMsg('')
    run.mutate(m.id, { onSuccess: () => setMsg(`Ricalcolo di ${m.name} completato.`) })
  }
  function onToggle(m: ModuleInfo) {
    if (m.enabled && !window.confirm(`Spegnere ${m.name}? I moduli che ne dipendono verranno disabilitati.`)) return
    setMsg('')
    toggle.mutate({ id: m.id, enable: !m.enabled }, { onSuccess: () => setMsg(`${m.name}: ${m.enabled ? 'spento' : 'acceso'}.`) })
  }

  if (isLoading) return <p>Caricamento…</p>
  return (
    <Card title="Moduli">
      <ErrorLine error={error ?? run.error ?? toggle.error} />
      {msg && <p role="status" className="mb-2 text-sm">{msg}</p>}
      <DataTable
        rows={data ?? []}
        rowKey={(m) => m.id}
        columns={[
          { key: 'name', header: 'Modulo', cell: (m) => <><strong>{m.name}</strong><div className="text-xs opacity-70">{m.id}</div></> },
          { key: 'state', header: 'Stato', cell: (m) => (m.enabled ? 'acceso' : `spento${m.reason ? ` (${m.reason})` : ''}`) },
          { key: 'health', header: 'Salute', cell: (m) => <span className={`rounded px-1.5 py-0.5 text-xs ${healthCls[m.health] ?? 'bg-slate-100 dark:bg-slate-700'}`}>{m.health}</span> },
          { key: 'deps', header: 'Dipendenze', cell: (m) => (
            <span className="text-xs">{m.dependsOn.join(', ') || '—'}{m.optionalDeps.length > 0 && <span className="opacity-70"> · opz.: {m.optionalDeps.join(', ')}</span>}</span>
          ) },
          { key: 'last', header: 'Ultimo run', cell: (m) => (m.lastRunAt ? new Date(m.lastRunAt).toLocaleString('it-IT') : 'mai') },
          { key: 'act', header: '', cell: (m) => (
            <div className="flex gap-1">
              <button className={btnCls} disabled={!m.enabled || busy(m.id)} onClick={() => onRun(m)}>Ricalcola</button>
              <button className={btnCls} disabled={busy(m.id)} onClick={() => onToggle(m)}>{m.enabled ? 'Spegni' : 'Accendi'}</button>
            </div>
          ) },
        ]}
      />
    </Card>
  )
}
EOF

w frontend/src/features/settings/HistoryTab.tsx <<'EOF'
import { useState } from 'react'
import { useHistory, useRollback } from '../../api/hooks'
import type { HistoryRow } from '../../api/shape'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { EmptyState } from '../../components/EmptyState'
import { btnCls, ErrorLine, inputCls } from '../../components/ui'

const show = (v: unknown): string => {
  const s = JSON.stringify(v) ?? ''
  return s.length > 60 ? `${s.slice(0, 57)}…` : s
}

export function HistoryTab() {
  const { data, isLoading, error } = useHistory()
  const rollback = useRollback()
  const [key, setKey] = useState('')
  const [reason, setReason] = useState('')
  const [msg, setMsg] = useState('')
  const [localError, setLocalError] = useState('')
  const rows = (data ?? []).filter((r) => !key || r.key === key)
  const keys = [...new Set((data ?? []).map((r) => r.key))].sort()

  function restore(k: string, toVersion: number | null, label: string) {
    setMsg('')
    if (!reason.trim()) return setLocalError('Indica il motivo del ripristino.')
    setLocalError('')
    if (!window.confirm(`Ripristinare ${k} a ${label}?`)) return
    rollback.mutate({ key: k, toVersion, reason: reason.trim() }, { onSuccess: () => setMsg(`${k} ripristinato a ${label}.`) })
  }

  if (isLoading) return <p>Caricamento…</p>
  return (
    <Card title="Storico della configurazione">
      <div className="mb-3 grid gap-2 sm:grid-cols-2">
        <label className="text-sm">Parametro
          <select className={inputCls} value={key} onChange={(e) => setKey(e.target.value)}>
            <option value="">tutti</option>
            {keys.map((k) => <option key={k} value={k}>{k}</option>)}
          </select>
        </label>
        <label className="text-sm">Motivo del ripristino
          <input className={inputCls} value={reason} onChange={(e) => setReason(e.target.value)} />
        </label>
      </div>
      {key && <button className={`${btnCls} mb-3`} disabled={rollback.isPending} onClick={() => restore(key, null, 'valore di fabbrica')}>Ripristina il valore di fabbrica</button>}
      <ErrorLine error={error ?? rollback.error ?? (localError ? new Error(localError) : null)} />
      {msg && <p role="status" className="mb-2 text-sm">{msg}</p>}
      <DataTable<HistoryRow>
        rows={rows}
        rowKey={(r, i) => `${r.key}-${r.version ?? i}-${i}`}
        empty={<EmptyState title="Nessuna modifica registrata">Le modifiche ai parametri, con il loro motivo, compariranno qui.</EmptyState>}
        columns={[
          { key: 'at', header: 'Quando', cell: (r) => (r.at ? new Date(r.at).toLocaleString('it-IT') : '—') },
          { key: 'key', header: 'Parametro', cell: (r) => r.key },
          { key: 'ver', header: 'Versione', cell: (r) => r.version ?? '—' },
          { key: 'val', header: 'Valore', cell: (r) => <code className="text-xs">{show(r.value)}</code> },
          { key: 'why', header: 'Motivo', cell: (r) => r.reason || '—' },
          { key: 'act', header: '', cell: (r) => r.version !== null && (
            <button className={btnCls} disabled={rollback.isPending} onClick={() => restore(r.key, r.version, `versione ${r.version}`)}>Ripristina</button>
          ) },
        ]}
      />
    </Card>
  )
}
EOF

w backend/src/brain/core/static.py <<'EOF'
"""Serve la build statica del frontend (SPA) dallo stesso container dell'API."""
from pathlib import Path

from fastapi import FastAPI, HTTPException
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles


def mount_spa(app: FastAPI, directory: str) -> None:
    """Monta `directory` (build Vite). Da chiamare DOPO i router. Senza index.html non fa nulla."""
    root = Path(directory).resolve()
    index = root / "index.html"
    if not index.is_file():
        return
    if (root / "assets").is_dir():
        app.mount("/assets", StaticFiles(directory=root / "assets"), name="assets")

    @app.get("/{path:path}", include_in_schema=False)
    def spa(path: str) -> FileResponse:
        if path == "api" or path.startswith("api/"):
            raise HTTPException(status_code=404)
        candidate = (root / path).resolve()
        if path and candidate.is_file() and root in candidate.parents:
            return FileResponse(candidate)
        return FileResponse(index)
EOF

# --- docs/DECISIONS.md (aggiunta anti-duplicato) ---
mkdir -p docs
[ -f docs/DECISIONS.md ] || printf '# Decisioni\n' > docs/DECISIONS.md
if ! grep -q '^## Passo 5a' docs/DECISIONS.md; then
  printf '\n## Passo 5a (frontend, infrastruttura)\n\n| # | Scelta | Alternative | Motivo |\n|---|--------|-------------|--------|\n' >> docs/DECISIONS.md
fi
d() { if grep -q "^| $1 |" docs/DECISIONS.md; then echo "già presente: $1"; else printf '| %s | %s |\n' "$1" "$2" >> docs/DECISIONS.md; echo "aggiunto: $1"; fi; }
d P5a-1 'Tailwind v4 con `@tailwindcss/vite` (dipendenza in più, fuori da 17.10). | Tailwind v3 + postcss + autoprefixer (due dipendenze in più) | Meno pacchetti; `dark:` segue già `prefers-color-scheme`.'
d P5a-2 'Altre devDependencies minime: `@vitejs/plugin-react`, `@types/react`, `@types/react-dom`, `jsdom`, `@testing-library/{react,dom,user-event}`. React 18.3. | Test senza DOM | Necessarie per Vite e per testare ConfigForm. Versioni bloccate da package-lock.'
d P5a-3 'Le risposte di config e moduli sono dict senza modello in OpenAPI: lettura difensiva in `api/shape.ts` e `api/configSchema.ts`. I corpi delle richieste usano i tipi di `schema.d.ts`. | Tipi scritti a mano | Vieta 17.7; se il backend dichiara `response_model` passare ai tipi generati.'
d P5a-4 'Servizio: FastAPI serve `frontend/dist` (`core/static.py`, `BRAIN_STATIC_DIR`, default `/app/static`), montato come volume in compose; `npm run build` a mano. In sviluppo proxy `/api` di Vite. | Nodo multistage nel Dockerfile | Nessun cambio al Dockerfile, stesso container e stessa origine.'
d P5a-5 'ConfigForm: un PUT per chiave modificata, in sequenza; motivo obbligatorio; casella di conferma per i parametri `dangerous` (campo `confirm`). Errori 422 sul campo. | Un solo salvataggio per modulo | L API accetta una chiave alla volta; il motivo alimenta lo storico.'
d P5a-6 'Mappe e liste con `widget=weekdays` hanno sette campi lun-dom (chiavi numeriche 0-6 mostrate come giorni); le altre mappe righe chiave/valore; le liste generiche testo separato da virgole. | Solo JSON grezzo | Copre h_soft_by_weekday in entrambe le forme.'
d P5a-7 'Inserimento rapido: `QuickIn.hours` inviato come mappa categoria→ore (QuickIn non ha un campo categoria); categorie dalla tassonomia `time_category`. | Una sola cifra totale | 10.1 e 17.7: una cifra per categoria. Da verificare con schema.d.ts.'
d P5a-8 'Ripristino: `to_version` = campo `version` della riga di storico; «valore di fabbrica» = `to_default`. | Calcolare il valore nel client | Il backend decide la semantica; da verificare.'
d P5a-9 'Menu solo da /api/modules (moduli accesi con `ui`), più «Impostazioni». Le rotte non note finiscono in una pagina segnaposto. | Menu fisso | Regola 17.4 punto 3.'
d P5a-10 'Schede di Impostazioni in stato locale, non nell URL. Nessun token API nel client. | Rotte annidate | Meno codice; se `security.py` richiede un token, aggiungere l header in `client.ts`.'

# FINE SCRIPT