#!/usr/bin/env bash
# Passo 5b (1/2): helper condivisi, Briefing, Oggi.
set -euo pipefail
cd "$(dirname "$0")/.."
w() { local f="$1"; if [[ -e "$f" && "${FORCE:-0}" != 1 ]]; then echo "SALTATO (esiste): $f"; cat >/dev/null; return; fi; mkdir -p "$(dirname "$f")"; cat >"$f"; echo "scritto: $f"; }

w frontend/src/api/queries.ts <<'EOF'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { call, type ApiPath, type CallOptions } from './client'

export function useGet(path: ApiPath, o: CallOptions = {}, enabled = true) {
  return useQuery({ queryKey: [path, o.params ?? {}, o.query ?? {}], queryFn: () => call<unknown>('GET', path, o), enabled })
}

/** Mutazione generica: dopo ogni scrittura riallinea tutte le query. */
export function useSend(method: 'POST' | 'PUT' | 'PATCH' | 'DELETE', path: ApiPath) {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: (o: CallOptions = {}) => call<unknown>(method, path, o),
    onSuccess: () => qc.invalidateQueries(),
  })
}
EOF

w frontend/src/api/records.ts <<'EOF'
import { listOf, str, type Rec } from './shape'

export type { Rec }
export const rowsOf = (raw: unknown): Rec[] => listOf(raw, 'items')
export const numOf = (v: unknown): number | null => {
  const n = typeof v === 'string' && v.trim() !== '' ? Number(v) : v
  return typeof n === 'number' && Number.isFinite(n) ? n : null
}
export const labelOf = (r: Rec): string => str(r['pseudonym'] ?? r['name'] ?? r['label'] ?? r['code'], str(r['id']).slice(0, 8))

const pad = (n: number) => String(n).padStart(2, '0')
export const ymd = (d: Date): string => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`
export const addDays = (d: Date, n: number): Date => {
  const x = new Date(d)
  x.setDate(x.getDate() + n)
  return x
}
export const mondayOf = (d: Date): Date => addDays(d, -((d.getDay() + 6) % 7))
export const fmtDate = (s: unknown): string => {
  if (!s) return '—'
  const d = new Date(String(s))
  return Number.isNaN(d.getTime()) ? String(s) : d.toLocaleDateString('it-IT')
}
export const fmtDateTime = (s: unknown): string => {
  if (!s) return '—'
  const d = new Date(String(s))
  return Number.isNaN(d.getTime()) ? String(s) : d.toLocaleString('it-IT')
}
export const eur = (v: unknown): string => {
  const n = numOf(v)
  return n === null ? '—' : n.toLocaleString('it-IT', { style: 'currency', currency: 'EUR' })
}
EOF

w frontend/src/components/Field.tsx <<'EOF'
import type { ReactNode } from 'react'

export function Field({ label, children }: { label: string; children: ReactNode }) {
  return (
    <label className="block text-sm">
      <span className="mb-0.5 block">{label}</span>
      {children}
    </label>
  )
}
EOF

w frontend/src/components/Tabs.tsx <<'EOF'
export function Tabs<T extends string>({ tabs, value, onChange }: { tabs: ReadonlyArray<readonly [T, string]>; value: T; onChange: (t: T) => void }) {
  return (
    <div role="tablist" className="flex gap-1 overflow-x-auto">
      {tabs.map(([id, label]) => (
        <button key={id} role="tab" aria-selected={value === id} onClick={() => onChange(id)}
          className={`whitespace-nowrap rounded-md px-3 py-1 text-sm ${value === id ? 'bg-indigo-600 text-white' : 'hover:bg-slate-200 dark:hover:bg-slate-700'}`}>
          {label}
        </button>
      ))}
    </div>
  )
}
EOF

w frontend/src/components/Async.tsx <<'EOF'
import type { ReactNode } from 'react'
import { ErrorLine } from './ui'

export function Async<T>({ q, children }: { q: { isLoading: boolean; error: unknown; data: T | undefined }; children: (d: T) => ReactNode }) {
  if (q.isLoading) return <p className="text-sm">Caricamento…</p>
  if (q.error) return <ErrorLine error={q.error} />
  return <>{children(q.data as T)}</>
}
EOF

w frontend/src/components/AutoView.tsx <<'EOF'
// Visualizzatore generico per risposte di cui non è dichiarata la forma: riconosce gli Estimate.
import { Fragment } from 'react'
import { isRec, type Rec } from '../api/shape'
import { DataTable } from './DataTable'
import { EstimateBadge, type EstimateLike } from './EstimateBadge'

const LABELS: Record<string, string> = {
  total_h: 'Ore totali', lesson_h: 'Lezioni (h)', prep_h: 'Preparazione (h)', admin_h: 'Amministrazione (h)',
  content_h: 'Contenuti (h)', h_target: 'Ore consigliate', alerts: 'Allarmi', generated_at: 'Generato il',
  computed_at: 'Calcolato il', status: 'Stato', plan_on: 'Piano del',
}
const HIDDEN = new Set(['id', 'run_id', 'config_version', 'module_version'])
const ISO = /^\d{4}-\d{2}-\d{2}T/

export const human = (k: string): string => LABELS[k] ?? k.charAt(0).toUpperCase() + k.slice(1).replace(/_/g, ' ')
export const isEstimate = (v: unknown): v is EstimateLike & Rec => isRec(v) && typeof v['n'] === 'number' && ('mean' in v || 'status' in v)
export const isEmptyData = (v: unknown): boolean =>
  v == null || (Array.isArray(v) && v.length === 0) || (isRec(v) && Object.keys(v).length === 0)

export function AutoView({ value, depth = 0 }: { value: unknown; depth?: number }) {
  if (value == null) return <span className="opacity-60">—</span>
  if (isEstimate(value)) return <EstimateBadge estimate={value} />
  if (typeof value === 'number') return <>{value.toLocaleString('it-IT', { maximumFractionDigits: 2 })}</>
  if (typeof value === 'boolean') return <>{value ? 'sì' : 'no'}</>
  if (typeof value === 'string') return <>{ISO.test(value) ? new Date(value).toLocaleString('it-IT') : value}</>
  if (Array.isArray(value)) {
    if (value.length === 0) return <span className="opacity-60">—</span>
    if (value.every(isRec) && depth < 3) {
      const rows = value as Rec[]
      const keys = [...new Set(rows.flatMap((r) => Object.keys(r)))].filter((k) => !HIDDEN.has(k)).slice(0, 8)
      return (
        <DataTable<Rec> rows={rows} rowKey={(_, i) => String(i)}
          columns={keys.map((k) => ({ key: k, header: human(k), cell: (r) => <AutoView value={r[k]} depth={depth + 1} /> }))} />
      )
    }
    return <>{value.map((x) => (isRec(x) ? JSON.stringify(x) : String(x))).join(', ')}</>
  }
  if (isRec(value)) {
    if (depth >= 3) return <code className="text-xs">{JSON.stringify(value)}</code>
    return (
      <dl className="grid grid-cols-[max-content_1fr] gap-x-4 gap-y-1 text-sm">
        {Object.entries(value).filter(([k]) => !HIDDEN.has(k)).map(([k, v]) => (
          <Fragment key={k}>
            <dt className="opacity-70">{human(k)}</dt>
            <dd><AutoView value={v} depth={depth + 1} /></dd>
          </Fragment>
        ))}
      </dl>
    )
  }
  return <>{String(value)}</>
}
EOF

w frontend/src/components/series.ts <<'EOF'
// Riconosce serie settimanali con intervallo in risposte di forma non dichiarata.
import { isRec, str, type Rec } from '../api/shape'
import { numOf } from '../api/records'
import { isEstimate } from './AutoView'

export interface Point { x: string; lo: number | null; mid: number; hi: number | null; cap: number | null }
export interface Series { name: string; points: Point[] }

const X = ['week_start', 'week', 'week_on', 'week_of', 'starts_on', 'date']
const first = (r: Rec, keys: string[]): number | null => {
  for (const k of keys) {
    const n = numOf(r[k])
    if (n !== null) return n
  }
  return null
}

function pointOf(r: Rec): Point | null {
  const xk = X.find((k) => typeof r[k] === 'string')
  if (!xk) return null
  const est = Object.values(r).find(isEstimate)
  const lo = est ? numOf(est.lo80) : first(r, ['q10', 'lo80', 'lo', 'p10'])
  const mid = est ? numOf(est.mean) : first(r, ['q50', 'mean', 'median', 'p50'])
  const hi = est ? numOf(est.hi80) : first(r, ['q90', 'hi80', 'hi', 'p90'])
  if (mid === null) return null
  return { x: str(r[xk]), lo, mid, hi, cap: first(r, ['capacity_h', 'capacity', 'capacity_hours', 'weekly_capacity']) }
}

export function detectSeries(raw: unknown): Series[] | null {
  const groups = new Map<string, Point[]>()
  const add = (name: string, rows: unknown[]) => {
    for (const r of rows) {
      const p = isRec(r) ? pointOf(r) : null
      if (p && isRec(r)) {
        const g = str(r['segment_code'] ?? r['segment'], name)
        groups.set(g, [...(groups.get(g) ?? []), p])
      }
    }
  }
  const walk = (name: string, v: unknown, d: number) => {
    if (Array.isArray(v)) add(name, v)
    else if (isRec(v) && d < 2) for (const [k, x] of Object.entries(v)) walk(k, x, d + 1)
  }
  walk('Totale', raw, 0)
  const out = [...groups].map(([name, points]) => ({ name, points: points.sort((a, b) => (a.x < b.x ? -1 : 1)) }))
  return out.length > 0 ? out : null
}
EOF

w frontend/src/components/QuantileChart.tsx <<'EOF'
import type { Point } from './series'

const W = 640, H = 220, L = 40, R = 10, T = 10, B = 28

export function QuantileChart({ name, points, unit = 'h' }: { name: string; points: Point[]; unit?: string }) {
  const max = Math.max(1, ...points.flatMap((p) => [p.hi ?? p.mid, p.mid, p.cap ?? 0])) * 1.1
  const x = (i: number) => L + (points.length > 1 ? (i * (W - L - R)) / (points.length - 1) : (W - L - R) / 2)
  const y = (v: number) => T + (H - T - B) * (1 - v / max)
  const band = points.every((p) => p.lo !== null && p.hi !== null)
  const top = points.map((p, i) => `${x(i)},${y(p.hi ?? p.mid)}`)
  const bottom = points.map((p, i) => `${x(i)},${y(p.lo ?? p.mid)}`).reverse()
  const caps = points.flatMap((p, i) => (p.cap !== null ? [`${x(i)},${y(p.cap)}`] : []))
  const step = Math.ceil(points.length / 8)
  return (
    <figure className="space-y-1">
      <figcaption className="text-sm font-medium">{name}</figcaption>
      <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label={`Previsione ${name}`} className="w-full">
        {[0, max / 2, max].map((v) => (
          <g key={v}>
            <line x1={L} x2={W - R} y1={y(v)} y2={y(v)} className="stroke-slate-300 dark:stroke-slate-600" />
            <text x={L - 4} y={y(v) + 4} textAnchor="end" className="fill-slate-500 text-[10px] dark:fill-slate-400">{Math.round(v)}</text>
          </g>
        ))}
        {band && <polygon points={[...top, ...bottom].join(' ')} className="fill-indigo-200 dark:fill-indigo-900" />}
        <polyline points={points.map((p, i) => `${x(i)},${y(p.mid)}`).join(' ')} fill="none" className="stroke-indigo-600 dark:stroke-indigo-400" strokeWidth={2} />
        {caps.length > 1 && <polyline points={caps.join(' ')} fill="none" strokeDasharray="5 4" className="stroke-red-500" strokeWidth={1.5} />}
        {points.map((p, i) => i % step === 0 && (
          <text key={p.x} x={x(i)} y={H - 10} textAnchor="middle" className="fill-slate-500 text-[10px] dark:fill-slate-400">{p.x.slice(5)}</text>
        ))}
      </svg>
      <p className="text-xs opacity-70">Linea: valore centrale ({unit}). Banda: intervallo 80%.{caps.length > 1 ? ' Tratteggio rosso: capacità.' : ''}</p>
    </figure>
  )
}
EOF

w frontend/src/features/briefing/RecommendationCard.tsx <<'EOF'
import { useState } from 'react'
import type { Schemas } from '../../api/client'
import { rowsOf } from '../../api/records'
import { useSend } from '../../api/queries'
import { str, type Rec } from '../../api/shape'
import { isEstimate } from '../../components/AutoView'
import { EstimateBadge } from '../../components/EstimateBadge'
import { btnCls, ErrorLine, inputCls } from '../../components/ui'
import { numOf } from '../../api/records'

type Status = Schemas['FeedbackIn']['status']
const BUTTONS: Array<[Status, string]> = [['accepted', 'Eseguita'], ['ignored', 'Ignorata'], ['disagreed', 'Non d’accordo']]

export function RecommendationCard({ rec, tone = 'action' }: { rec: Rec; tone?: 'action' | 'alert' }) {
  const [why, setWhy] = useState(false)
  const [note, setNote] = useState('')
  const send = useSend('POST', '/api/M12_recommender/recommendations/{rec_id}/feedback')
  const id = str(rec['id'])
  const answer = (status: Status) => {
    const body: Schemas['FeedbackIn'] = { status, note: note.trim() || null }
    send.mutate({ params: { rec_id: id }, body })
  }
  const rationale = rowsOf(rec['rationale'])
  const effort = numOf(rec['effort_hours'])
  const score = numOf(rec['score'])
  const border = tone === 'alert' || rec['blocking'] === true ? 'border-red-400 dark:border-red-600' : 'border-slate-200 dark:border-slate-700'
  return (
    <article className={`space-y-2 rounded-lg border ${border} bg-white p-3 dark:bg-slate-800`}>
      <div className="flex flex-wrap items-center gap-2">
        <h3 className="font-medium">{str(rec['title'])}</h3>
        {rec['blocking'] === true && <span className="rounded bg-red-100 px-1.5 text-xs text-red-800 dark:bg-red-900 dark:text-red-200">bloccante</span>}
      </div>
      <p className="text-sm">{str(rec['action'])}</p>
      <p className="text-xs opacity-70">
        {effort !== null && `Sforzo ≈ ${effort} h · `}Confidenza: {str(rec['confidence'], '—')}
        {score !== null && ` · Punteggio ${score.toLocaleString('it-IT', { maximumFractionDigits: 1 })}`}
      </p>
      {isEstimate(rec['expected_value']) && <p className="text-sm">Valore atteso: <EstimateBadge estimate={rec['expected_value']} /></p>}
      <button type="button" className={btnCls} aria-expanded={why} onClick={() => setWhy(!why)}>Perché?</button>
      {why && (
        <ul className="list-disc space-y-1 pl-5 text-sm">
          {rationale.length === 0 && <li>Nessun dettaglio registrato.</li>}
          {rationale.map((e, i) => (
            <li key={i}>{str(e['label'])}: {str(e['value'])} {isEstimate(e['estimate']) && <EstimateBadge estimate={e['estimate']} />}</li>
          ))}
        </ul>
      )}
      <input aria-label="Nota (facoltativa)" placeholder="Nota (facoltativa)" className={inputCls} value={note} onChange={(e) => setNote(e.target.value)} />
      <div className="flex flex-wrap gap-2">
        {BUTTONS.map(([s, label]) => (
          <button key={s} type="button" className={btnCls} disabled={send.isPending} onClick={() => answer(s)}>{label}</button>
        ))}
      </div>
      <ErrorLine error={send.error} />
    </article>
  )
}
EOF

w frontend/src/features/briefing/BriefingPage.tsx <<'EOF'
// Briefing (11.5): 1 Oggi, 2 Le 3 azioni, 3 Allarmi, 4 Stato dei modelli, 5 Una domanda.
import { Link } from 'react-router-dom'
import { useTaxonomies } from '../../api/hooks'
import { useGet } from '../../api/queries'
import { fmtDate, fmtDateTime, numOf, rowsOf } from '../../api/records'
import { isRec, str, type Rec } from '../../api/shape'
import { Async } from '../../components/Async'
import { AutoView, isEmptyData } from '../../components/AutoView'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { EmptyState } from '../../components/EmptyState'
import { RecommendationCard } from './RecommendationCard'

function TodayCard({ today }: { today: Rec | null }) {
  const cats = useTaxonomies('time_category')
  const label = (c: string) => cats.data?.find((t) => t.code === c)?.label ?? c
  if (!today)
    return (
      <EmptyState title="Nessun piano per oggi" action={<Link className="text-indigo-600 underline dark:text-indigo-400" to="/impostazioni">Vai ai moduli</Link>}>
        Registra le ore dei giorni scorsi con «+ Ore» e le lezioni in calendario, poi ricalcola il modulo Capacità in Impostazioni → Moduli.
      </EmptyState>
    )
  const hours = isRec(today['hours']) ? Object.entries(today['hours']) : []
  return (
    <div className="space-y-2">
      <p>Ore consigliate: <strong>{numOf(today['total_h'])?.toLocaleString('it-IT') ?? '—'} h</strong> <span className="text-xs opacity-70">(piano del {fmtDate(today['plan_on'])})</span></p>
      <DataTable<[string, unknown]> rows={hours} rowKey={([c]) => c}
        columns={[{ key: 'c', header: 'Categoria', cell: ([c]) => label(c) }, { key: 'h', header: 'Ore', align: 'right', cell: ([, h]) => numOf(h)?.toLocaleString('it-IT') ?? '—' }]} />
    </div>
  )
}

export function BriefingPage() {
  const q = useGet('/api/M12_recommender/briefing')
  const cal = useGet('/api/M11_journal/calibration')
  return (
    <div className="space-y-4">
      <h1 className="text-xl font-semibold">Briefing</h1>
      <Async q={q}>
        {(raw) => {
          const b: Rec = isRec(raw) ? raw : {}
          const actions = rowsOf(b['actions'])
          const alerts = rowsOf(b['alerts'])
          const missing = rowsOf(b['missing'])
          const health = rowsOf(b['health'])
          return (
            <>
              <p className="text-xs opacity-70">Generato il {fmtDateTime(b['generated_at'])}</p>
              <Card title="Oggi"><TodayCard today={isRec(b['today']) ? b['today'] : null} /></Card>
              <Card title="Le azioni di oggi">
                {actions.length === 0 ? (
                  <EmptyState title="Nessuna azione proposta">Registra lead, lezioni, pagamenti e ore: il briefing propone le azioni quando ci sono dati sufficienti.</EmptyState>
                ) : (
                  <div className="space-y-3">{actions.map((r) => <RecommendationCard key={str(r['id'])} rec={r} />)}</div>
                )}
              </Card>
              {alerts.length > 0 && (
                <Card title="Allarmi"><div className="space-y-3">{alerts.map((r) => <RecommendationCard key={str(r['id'])} rec={r} tone="alert" />)}</div></Card>
              )}
              <Card title="Stato dei modelli">
                <DataTable<Rec> rows={health} rowKey={(r) => str(r['module_id'])}
                  empty={<p className="text-sm">Nessun modulo registrato.</p>}
                  columns={[
                    { key: 'm', header: 'Modulo', cell: (r) => str(r['module_id']) },
                    { key: 's', header: 'Stato', cell: (r) => (r['enabled'] === false ? `spento${r['disabled_reason'] ? ` (${str(r['disabled_reason'])})` : ''}` : 'acceso') },
                    { key: 'h', header: 'Salute', cell: (r) => str(r['health']) },
                    { key: 'l', header: 'Ultimo run', cell: (r) => fmtDateTime(r['last_run_at']) },
                  ]} />
                {!cal.error && !isEmptyData(cal.data) && (
                  <details className="mt-3"><summary className="cursor-pointer text-sm">Calibrazione recente</summary><div className="mt-2"><AutoView value={cal.data} /></div></details>
                )}
              </Card>
              <Card title="Una domanda">
                {missing[0] ? <RecommendationCard rec={missing[0]} /> : <p className="text-sm">Nessun dato mancante da registrare.</p>}
              </Card>
            </>
          )
        }}
      </Async>
    </div>
  )
}
EOF

w frontend/src/features/briefing/BriefingPage.test.tsx <<'EOF'
import { render, screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { MemoryRouter } from 'react-router-dom'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { BriefingPage } from './BriefingPage'

const ID = '11111111-1111-1111-1111-111111111111'
const BRIEF = {
  generated_at: '2026-12-01T08:00:00Z', today: null, alerts: [], missing: [], health: [],
  actions: [{ id: ID, kind: 'lead_stale', title: 'Ricontatta L1', action: 'Scrivi oggi', rationale: [], expected_value: null, effort_hours: 0.25, confidence: 'alta', blocking: false, score: 3 }],
}

function mockFetch() {
  const fn = vi.fn(async (url: string) => {
    const body = url.includes('/briefing') ? BRIEF : url.includes('/feedback') ? {} : []
    return new Response(JSON.stringify(body), { status: 200, headers: { 'Content-Type': 'application/json' } })
  })
  vi.stubGlobal('fetch', fn)
  return fn
}

afterEach(() => vi.unstubAllGlobals())

describe('BriefingPage', () => {
  it('«Eseguita» invia il feedback giusto con la nota', async () => {
    const fn = mockFetch()
    const client = new QueryClient({ defaultOptions: { queries: { retry: false } } })
    render(<QueryClientProvider client={client}><MemoryRouter><BriefingPage /></MemoryRouter></QueryClientProvider>)
    const user = userEvent.setup()
    await screen.findByText('Ricontatta L1')
    await user.type(screen.getByLabelText('Nota (facoltativa)'), 'fatto')
    await user.click(screen.getByRole('button', { name: 'Eseguita' }))
    const url = `/api/M12_recommender/recommendations/${ID}/feedback`
    await waitFor(() => expect(fn).toHaveBeenCalledWith(url, expect.objectContaining({ method: 'POST' })))
    const init = fn.mock.calls.find((c) => c[0] === url)?.[1] as unknown as RequestInit
    expect(JSON.parse(String(init.body))).toEqual({ status: 'accepted', note: 'fatto' })
  })
})
EOF

w frontend/src/features/today/DayLogForm.tsx <<'EOF'
// Modulo di fine giornata: una cifra per categoria + energia 1-5. Precompila da ciò che è già registrato.
import { useEffect, useState } from 'react'
import type { Schemas } from '../../api/client'
import { useTaxonomies } from '../../api/hooks'
import { useGet, useSend } from '../../api/queries'
import { fmtDate, numOf, rowsOf, ymd } from '../../api/records'
import { str } from '../../api/shape'
import { Card } from '../../components/Card'
import { btnPrimary, ErrorLine, inputCls } from '../../components/ui'

export function DayLogForm() {
  const [day, setDay] = useState(() => ymd(new Date()))
  const cats = useTaxonomies('time_category')
  const logs = useGet('/api/M08_capacity/time-logs', { query: { from: day, to: day } })
  const save = useSend('POST', '/api/M08_capacity/time-logs/quick')
  const [hours, setHours] = useState<Record<string, string>>({})
  const [energy, setEnergy] = useState('')
  const [note, setNote] = useState('')
  const [msg, setMsg] = useState('')

  useEffect(() => {
    const h: Record<string, string> = {}
    let e = ''
    for (const r of rowsOf(logs.data)) {
      const c = str(r['category'] ?? r['category_code'])
      const n = numOf(r['hours'])
      if (c && n !== null) h[c] = String(n)
      if (r['energy'] != null) e = String(r['energy'])
    }
    setHours(h)
    setEnergy(e)
  }, [logs.dataUpdatedAt, day])

  function submit(ev: React.FormEvent) {
    ev.preventDefault()
    const entries = Object.entries(hours).filter(([, v]) => v.trim() !== '').map(([k, v]) => [k, Number(v.replace(',', '.'))] as const)
    if (entries.length === 0) return setMsg('Inserisci almeno una cifra.')
    if (entries.some(([, n]) => !Number.isFinite(n) || n < 0)) return setMsg('Le ore devono essere numeri non negativi.')
    const body: Schemas['QuickIn'] = { log_on: day, hours: Object.fromEntries(entries), energy: energy ? Number(energy) : null, note: note || null }
    setMsg('')
    save.mutate({ body }, {
      onSuccess: (data) => {
        const tot = rowsOf(data).reduce((s, r) => s + (numOf(r['hours']) ?? 0), 0)
        setMsg(`Registrato: ${tot.toLocaleString('it-IT')} h il ${fmtDate(day)}.`)
      },
    })
  }

  return (
    <Card title="Fine giornata">
      <form onSubmit={submit} className="space-y-3">
        <label className="block text-sm">Giorno<input type="date" className={inputCls} value={day} onChange={(e) => setDay(e.target.value)} /></label>
        {cats.data?.length === 0 && <p className="text-sm">Nessuna categoria di tempo: controlla le tassonomie in Impostazioni.</p>}
        <div className="grid grid-cols-2 gap-2 sm:grid-cols-3">
          {cats.data?.map((c) => (
            <label key={c.code} className="text-xs">{c.label}
              <input type="number" step="0.25" min="0" className={inputCls} value={hours[c.code] ?? ''} onChange={(e) => setHours({ ...hours, [c.code]: e.target.value })} />
            </label>
          ))}
        </div>
        <div className="grid gap-2 sm:grid-cols-2">
          <label className="text-sm">Energia (1-5)
            <select className={inputCls} value={energy} onChange={(e) => setEnergy(e.target.value)}>
              <option value="">non indicata</option>
              {[1, 2, 3, 4, 5].map((n) => <option key={n} value={n}>{n}</option>)}
            </select>
          </label>
          <label className="text-sm">Nota<input className={inputCls} value={note} onChange={(e) => setNote(e.target.value)} /></label>
        </div>
        <div className="flex items-center gap-3">
          <button type="submit" className={btnPrimary} disabled={save.isPending}>Salva</button>
          {msg && <span role="status" className="text-sm">{msg}</span>}
        </div>
        <ErrorLine error={save.error} />
      </form>
    </Card>
  )
}
EOF

w frontend/src/features/today/TodayPage.tsx <<'EOF'
import { useGet } from '../../api/queries'
import { isRec, strList } from '../../api/shape'
import { Async } from '../../components/Async'
import { AutoView, isEmptyData } from '../../components/AutoView'
import { Card } from '../../components/Card'
import { EmptyState } from '../../components/EmptyState'
import { DayLogForm } from './DayLogForm'

const PLAN_ALERTS: Record<string, string> = {
  overload: 'Sovraccarico: le ore fisse superano il massimo del giorno.',
  rest_day_lessons: 'Ci sono lezioni in un giorno di riposo.',
  wellbeing: 'Carico alto da più settimane: i contenuti di oggi sono sospesi.',
}

export function TodayPage() {
  const plan = useGet('/api/M08_capacity/plan')
  return (
    <div className="space-y-4">
      <h1 className="text-xl font-semibold">Oggi</h1>
      <Card title="Piano del giorno">
        <Async q={plan}>
          {(d) => {
            if (isEmptyData(d))
              return <EmptyState title="Piano non disponibile">Registra le ore con «+ Ore» e le lezioni in calendario: il piano compare quando il modulo Capacità ha dati.</EmptyState>
            const alerts = isRec(d) ? strList(d['alerts']) : []
            return (
              <div className="space-y-3">
                {alerts.map((a) => <p key={a} role="alert" className="text-sm text-red-600 dark:text-red-400">{PLAN_ALERTS[a] ?? a}</p>)}
                <AutoView value={d} />
              </div>
            )
          }}
        </Async>
      </Card>
      <DayLogForm />
    </div>
  )
}
EOF

# FINE SCRIPT