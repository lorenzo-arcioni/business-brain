#!/usr/bin/env bash
# Passo 5a (1/2): frontend, configurazione, client API, componenti, test.
set -euo pipefail
cd "$(dirname "$0")/.."
w() { local f="$1"; if [[ -e "$f" && "${FORCE:-0}" != 1 ]]; then echo "SALTATO (esiste): $f"; cat >/dev/null; return; fi; mkdir -p "$(dirname "$f")"; cat >"$f"; echo "scritto: $f"; }

w frontend/package.json <<'EOF'
{
  "name": "business-brain-frontend",
  "private": true,
  "version": "0.1.0",
  "type": "module",
  "scripts": {
    "dev": "vite",
    "build": "tsc --noEmit && vite build",
    "test": "vitest run",
    "gen-api": "openapi-typescript ${API_URL:-http://127.0.0.1:8000}/openapi.json -o src/api/schema.d.ts"
  },
  "dependencies": {
    "@tanstack/react-query": "^5.62.0",
    "react": "^18.3.1",
    "react-dom": "^18.3.1",
    "react-router-dom": "^6.28.0"
  },
  "devDependencies": {
    "@tailwindcss/vite": "^4.0.0",
    "@testing-library/dom": "^10.4.0",
    "@testing-library/react": "^16.1.0",
    "@testing-library/user-event": "^14.5.2",
    "@types/react": "^18.3.12",
    "@types/react-dom": "^18.3.1",
    "@vitejs/plugin-react": "^4.3.4",
    "jsdom": "^25.0.1",
    "openapi-typescript": "^7.4.4",
    "tailwindcss": "^4.0.0",
    "typescript": "^5.7.2",
    "vite": "^6.0.3",
    "vitest": "^2.1.8"
  }
}
EOF

w frontend/.gitignore <<'EOF'
node_modules
dist
EOF

w frontend/index.html <<'EOF'
<!doctype html>
<html lang="it">
  <head>
    <meta charset="UTF-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1.0" />
    <title>Business Brain</title>
  </head>
  <body>
    <div id="root"></div>
    <script type="module" src="/src/main.tsx"></script>
  </body>
</html>
EOF

w frontend/tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "target": "ES2022",
    "lib": ["ES2022", "DOM", "DOM.Iterable"],
    "module": "ESNext",
    "moduleResolution": "bundler",
    "jsx": "react-jsx",
    "strict": true,
    "noEmit": true,
    "isolatedModules": true,
    "skipLibCheck": true,
    "resolveJsonModule": true,
    "types": ["vite/client", "vitest/globals"]
  },
  "include": ["src", "vite.config.ts"]
}
EOF

w frontend/vite.config.ts <<'EOF'
import { defineConfig } from 'vitest/config'
import react from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'

// Sviluppo: il proxy inoltra /api al backend locale. Produzione: build statica servita da FastAPI.
export default defineConfig({
  plugins: [react(), tailwindcss()],
  server: { proxy: { '/api': 'http://127.0.0.1:8000' } },
  test: { environment: 'jsdom', globals: true, include: ['src/**/*.test.tsx'] },
})
EOF

w frontend/src/index.css <<'EOF'
@import "tailwindcss";

/* Tema chiaro/scuro: le varianti dark: di Tailwind seguono prefers-color-scheme. */
:root {
  color-scheme: light dark;
}
EOF

w frontend/src/main.tsx <<'EOF'
import React from 'react'
import ReactDOM from 'react-dom/client'
import { BrowserRouter } from 'react-router-dom'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { App } from './App'
import './index.css'

const client = new QueryClient({
  defaultOptions: { queries: { retry: 1, refetchOnWindowFocus: false } },
})

ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    <QueryClientProvider client={client}>
      <BrowserRouter>
        <App />
      </BrowserRouter>
    </QueryClientProvider>
  </React.StrictMode>,
)
EOF

w frontend/src/api/client.ts <<'EOF'
// Client fetch tipato sui percorsi di schema.d.ts (generato da `make gen-api`).
import type { components, paths } from './schema'

export type Schemas = components['schemas']
export type ApiPath = keyof paths & string

export class ApiError extends Error {
  readonly status: number
  readonly fields: Record<string, string>
  constructor(status: number, message: string, fields: Record<string, string> = {}) {
    super(message)
    this.name = 'ApiError'
    this.status = status
    this.fields = fields
  }
}

interface Detail {
  message: string
  fields: Record<string, string>
}

const LOC_IGNORED = ['body', 'query', 'path']

function parseDetail(detail: unknown): Detail {
  if (typeof detail === 'string') return { message: detail, fields: {} }
  if (Array.isArray(detail)) {
    const fields: Record<string, string> = {}
    const msgs: string[] = []
    for (const e of detail) {
      if (typeof e !== 'object' || e === null) continue
      const { loc, msg } = e as { loc?: unknown; msg?: unknown }
      const text = typeof msg === 'string' ? msg : 'Valore non valido'
      const path = Array.isArray(loc) ? loc.filter((x) => !LOC_IGNORED.includes(String(x))).join('.') : ''
      if (path) fields[path] = text
      msgs.push(path ? `${path}: ${text}` : text)
    }
    return { message: msgs.join('; '), fields }
  }
  if (typeof detail === 'object' && detail !== null) {
    const d = detail as Record<string, unknown>
    const errors = d['errors']
    if (Array.isArray(errors)) return parseDetail(errors)
    if (typeof errors === 'object' && errors !== null) {
      const fields = Object.fromEntries(Object.entries(errors).map(([k, v]) => [k, String(v)]))
      return { message: Object.values(fields).join('; '), fields }
    }
    if (typeof d['message'] === 'string') return { message: d['message'], fields: {} }
  }
  return { message: '', fields: {} }
}

function toApiError(status: number, detail: unknown): ApiError {
  const d = parseDetail(detail)
  switch (status) {
    case 422:
      return new ApiError(422, d.message ? `Dati non validi: ${d.message}` : 'Dati non validi.', d.fields)
    case 503:
      return new ApiError(503, `Servizio non disponibile: il modulo è spento o non ancora pronto.${d.message ? ` (${d.message})` : ''}`)
    case 404:
      return new ApiError(404, d.message || 'Risorsa non trovata.')
    case 409:
      return new ApiError(409, d.message || 'Operazione non consentita nello stato attuale.')
    case 401:
    case 403:
      return new ApiError(status, 'Accesso negato.')
    default:
      return new ApiError(status, d.message || `Errore del server (${status}).`)
  }
}

export interface CallOptions {
  params?: Record<string, string | number>
  query?: Record<string, string | number | boolean | undefined>
  body?: unknown
}

export async function call<T = unknown>(
  method: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE',
  path: ApiPath,
  o: CallOptions = {},
): Promise<T> {
  let url: string = path
  for (const [k, v] of Object.entries(o.params ?? {})) url = url.replace(`{${k}}`, encodeURIComponent(String(v)))
  const q = new URLSearchParams()
  for (const [k, v] of Object.entries(o.query ?? {})) if (v !== undefined) q.set(k, String(v))
  if (q.size > 0) url += `?${q.toString()}`
  let res: Response
  try {
    res = await fetch(url, {
      method,
      headers: o.body !== undefined ? { 'Content-Type': 'application/json' } : undefined,
      body: o.body !== undefined ? JSON.stringify(o.body) : undefined,
    })
  } catch {
    throw new ApiError(0, 'Server non raggiungibile. Controlla che il servizio sia avviato.')
  }
  if (!res.ok) {
    let detail: unknown
    try {
      detail = ((await res.json()) as { detail?: unknown }).detail
    } catch {
      detail = undefined
    }
    throw toApiError(res.status, detail)
  }
  if (res.status === 204) return undefined as T
  return (await res.json()) as T
}
EOF

w frontend/src/api/shape.ts <<'EOF'
// Lettura difensiva delle risposte che l'OpenAPI non descrive (dict liberi).
// I corpi delle richieste restano tipizzati da schema.d.ts.
export type Rec = Record<string, unknown>
export const isRec = (v: unknown): v is Rec => typeof v === 'object' && v !== null && !Array.isArray(v)
export const str = (v: unknown, d = ''): string => (typeof v === 'string' ? v : v == null ? d : String(v))
export const num = (v: unknown, d = 0): number => (typeof v === 'number' && Number.isFinite(v) ? v : d)
export const strList = (v: unknown): string[] => (Array.isArray(v) ? v.map(String) : [])

/** Estrae un elenco di oggetti da `[...]`, `{chiave: [...]}` o `{id: {...}}`. */
export function listOf(raw: unknown, ...keys: string[]): Rec[] {
  if (Array.isArray(raw)) return raw.filter(isRec)
  if (!isRec(raw)) return []
  const arr = keys.map((k) => raw[k]).find(Array.isArray) ?? Object.values(raw).find(Array.isArray)
  if (Array.isArray(arr)) return arr.filter(isRec)
  return Object.entries(raw).flatMap(([id, v]) => (isRec(v) ? [{ id, ...v }] : []))
}

export interface ModuleInfo {
  id: string
  name: string
  enabled: boolean
  health: string
  reason: string
  dependsOn: string[]
  optionalDeps: string[]
  ui: { route: string; label: string; order: number } | null
  lastRunAt: string
}

export function parseModules(raw: unknown): ModuleInfo[] {
  return listOf(raw, 'modules').map((m) => {
    const state = isRec(m['state']) ? m['state'] : {}
    const manifest = isRec(m['manifest']) ? m['manifest'] : {}
    const pick = (k: string): unknown => m[k] ?? state[k] ?? manifest[k]
    const ui = pick('ui')
    const status = str(pick('status'))
    return {
      id: str(pick('id')),
      name: str(pick('name'), str(pick('id'))),
      enabled: typeof pick('enabled') === 'boolean' ? pick('enabled') === true : ['enabled', 'abilitato', 'on'].includes(status),
      health: str(pick('health'), 'sconosciuta'),
      reason: str(pick('disabled_reason')),
      dependsOn: strList(pick('depends_on')),
      optionalDeps: strList(pick('optional_deps')),
      ui: isRec(ui) ? { route: str(ui['route']), label: str(ui['label']), order: num(ui['order'], 999) } : null,
      lastRunAt: str(pick('last_run_at')),
    }
  })
}

export interface Taxonomy {
  kind: string
  code: string
  label: string
  archived: boolean
}

export const parseTaxonomies = (raw: unknown): Taxonomy[] =>
  listOf(raw, 'items', 'taxonomies').map((t) => ({
    kind: str(t['kind']),
    code: str(t['code']),
    label: str(t['label'], str(t['code'])),
    archived: t['archived'] === true,
  }))

/** Valori correnti: mappa chiave→valore, oppure elenco di {key, value}. */
export function parseConfigValues(raw: unknown): Record<string, unknown> {
  const unwrap = (v: unknown): unknown => (isRec(v) && 'value' in v && ('version' in v || 'updated_at' in v) ? v['value'] : v)
  if (Array.isArray(raw)) return Object.fromEntries(raw.filter(isRec).map((r) => [str(r['key']), unwrap(r)]))
  if (!isRec(raw)) return {}
  const inner = isRec(raw['values']) ? raw['values'] : isRec(raw['config']) ? raw['config'] : raw
  return Object.fromEntries(Object.entries(inner).map(([k, v]) => [k, unwrap(v)]))
}

export interface HistoryRow {
  key: string
  version: number | null
  value: unknown
  reason: string
  at: string
}

export const parseHistory = (raw: unknown): HistoryRow[] =>
  listOf(raw, 'items', 'history').map((r) => ({
    key: str(r['key']),
    version: typeof r['version'] === 'number' ? r['version'] : null,
    value: r['value'] ?? r['old_value'] ?? r['previous_value'] ?? r['new_value'] ?? null,
    reason: str(r['reason']),
    at: ['created_at', 'changed_at', 'updated_at', 'ts', 'at'].map((k) => str(r[k])).find(Boolean) ?? '',
  }))
EOF

w frontend/src/api/configSchema.ts <<'EOF'
// Dal JSON Schema unito di GET /api/config/schema alla lista di campi del form.
import { isRec, str, type Rec } from './shape'

export type Scalar = 'int' | 'float' | 'bool' | 'string'

export interface FieldDef {
  key: string
  module: string
  label: string
  group: string
  unit: string
  help: string
  kind: Scalar | 'list' | 'map'
  itemKind: Scalar
  options: string[] | null
  nullable: boolean
  widget: string
  dangerous: boolean
  sensitive: boolean
  default: unknown
}

function deref(p: unknown, root: Rec): Rec {
  if (!isRec(p)) return {}
  const ref = p['$ref']
  if (typeof ref === 'string') {
    const defs = root['$defs'] ?? root['definitions']
    const target = isRec(defs) ? defs[ref.split('/').pop() ?? ''] : undefined
    if (isRec(target)) return { ...deref(target, root), ...p }
  }
  return p
}

function scalarOf(t: string): Scalar {
  return t === 'integer' ? 'int' : t === 'number' ? 'float' : t === 'boolean' ? 'bool' : 'string'
}

function typeOf(p: Rec, root: Rec): { t: string; nullable: boolean; node: Rec } {
  let node = p
  let nullable = false
  const alts = p['anyOf'] ?? p['oneOf']
  if (Array.isArray(alts)) {
    const all = alts.map((a) => deref(a, root))
    const real = all.filter((a) => a['type'] !== 'null')
    nullable = real.length < all.length
    node = { ...(real[0] ?? {}), ...p }
  }
  let t: unknown = node['type']
  if (Array.isArray(t)) {
    nullable = nullable || t.includes('null')
    t = t.find((x) => x !== 'null')
  }
  return { t: typeof t === 'string' ? t : 'string', nullable, node }
}

const meta = (n: Rec, k: string): unknown => n[k] ?? n['x-' + k]
export const moduleOf = (key: string): string => {
  const p = key.split('.')
  return p[0] === 'modules' && p[1] ? p[1] : key.includes('.') ? (p[0] ?? '') : ''
}

function buildField(key: string, raw: unknown, root: Rec): FieldDef {
  const { t, nullable, node } = typeOf(deref(raw, root), root)
  let kind: FieldDef['kind'] = scalarOf(t)
  let itemKind: Scalar = 'string'
  if (t === 'array') {
    kind = 'list'
    itemKind = scalarOf(typeOf(deref(node['items'], root), root).t)
  } else if (t === 'object') {
    kind = 'map'
    const ap = node['additionalProperties']
    itemKind = isRec(ap) ? scalarOf(typeOf(deref(ap, root), root).t) : 'float'
  }
  const en = node['enum']
  return {
    key,
    module: moduleOf(key),
    label: str(meta(node, 'label') ?? node['title'], key.split('.').slice(-1)[0] ?? key),
    group: str(meta(node, 'group'), 'Generale'),
    unit: str(meta(node, 'unit')),
    help: str(meta(node, 'help') ?? node['description']),
    kind,
    itemKind,
    options: Array.isArray(en) ? en.filter((x) => x !== null).map(String) : null,
    nullable,
    widget: str(meta(node, 'widget')),
    dangerous: meta(node, 'dangerous') === true,
    sensitive: meta(node, 'sensitive') === true,
    default: node['default'],
  }
}

export function parseSchema(raw: unknown): FieldDef[] {
  if (!isRec(raw) || !isRec(raw['properties'])) return []
  const out: FieldDef[] = []
  for (const [k, v] of Object.entries(raw['properties'])) {
    const node = deref(v, raw)
    const sub = node['properties']
    if (!k.includes('.') && isRec(sub)) {
      for (const [pk, pv] of Object.entries(sub)) out.push(buildField(`${k}.${pk}`, pv, raw))
    } else {
      out.push(buildField(k, v, raw))
    }
  }
  return out
}
EOF

w frontend/src/api/hooks.ts <<'EOF'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { call, type Schemas } from './client'
import { parseSchema } from './configSchema'
import { parseConfigValues, parseHistory, parseModules, parseTaxonomies } from './shape'

export const useModules = () =>
  useQuery({ queryKey: ['modules'], queryFn: async () => parseModules(await call('GET', '/api/modules')) })

export const useConfigSchema = () =>
  useQuery({ queryKey: ['config', 'schema'], queryFn: async () => parseSchema(await call('GET', '/api/config/schema')), staleTime: Infinity })

export const useConfigValues = () =>
  useQuery({ queryKey: ['config', 'values'], queryFn: async () => parseConfigValues(await call('GET', '/api/config')) })

export const useHistory = () =>
  useQuery({ queryKey: ['config', 'history'], queryFn: async () => parseHistory(await call('GET', '/api/config/history')) })

export const useTaxonomies = (kind: string) =>
  useQuery({
    queryKey: ['taxonomies'],
    queryFn: async () => parseTaxonomies(await call('GET', '/api/M02_crm/taxonomies')),
    select: (rows) => rows.filter((t) => t.kind === kind && !t.archived),
  })

function useAfterConfigChange() {
  const qc = useQueryClient()
  return () => qc.invalidateQueries()
}

export function useSaveConfig() {
  const done = useAfterConfigChange()
  return useMutation({
    mutationFn: (a: { key: string; value: unknown; reason: string; confirm: boolean }) => {
      const body: Schemas['ConfigUpdate'] = { value: a.value, reason: a.reason, confirm: a.confirm }
      return call('PUT', '/api/config/{key}', { params: { key: a.key }, body })
    },
    onSuccess: done,
  })
}

export function useRollback() {
  const done = useAfterConfigChange()
  return useMutation({
    mutationFn: (a: { key: string; toVersion: number | null; reason: string }) => {
      const body = {
        key: a.key,
        reason: a.reason,
        confirm: true,
        ...(a.toVersion !== null ? { to_version: a.toVersion } : { to_default: true }),
      } as Schemas['RollbackBody']
      return call('POST', '/api/config/rollback', { body })
    },
    onSuccess: done,
  })
}

export function useRunModule() {
  const done = useAfterConfigChange()
  return useMutation({
    mutationFn: (id: string) => call('POST', '/api/modules/{module_id}/run', { params: { module_id: id } }),
    onSuccess: done,
  })
}

export function useToggleModule() {
  const done = useAfterConfigChange()
  return useMutation({
    mutationFn: (a: { id: string; enable: boolean }) =>
      call('POST', a.enable ? '/api/modules/{module_id}/enable' : '/api/modules/{module_id}/disable', { params: { module_id: a.id } }),
    onSuccess: done,
  })
}
EOF

w frontend/src/components/ui.tsx <<'EOF'
export const inputCls =
  'w-full rounded-md border border-slate-300 bg-white px-2 py-1 text-sm dark:border-slate-600 dark:bg-slate-800'
export const btnCls =
  'rounded-md border border-slate-300 px-3 py-1 text-sm hover:bg-slate-100 disabled:opacity-50 dark:border-slate-600 dark:hover:bg-slate-700'
export const btnPrimary =
  'rounded-md bg-indigo-600 px-3 py-1 text-sm font-medium text-white hover:bg-indigo-500 disabled:opacity-50'

export function ErrorLine({ error }: { error: unknown }) {
  if (!error) return null
  return (
    <p role="alert" className="text-sm text-red-600 dark:text-red-400">
      {error instanceof Error ? error.message : 'Errore imprevisto.'}
    </p>
  )
}
EOF

w frontend/src/components/Card.tsx <<'EOF'
import type { ReactNode } from 'react'

export function Card({ title, actions, children }: { title?: string; actions?: ReactNode; children: ReactNode }) {
  return (
    <section className="rounded-lg border border-slate-200 bg-white p-4 shadow-sm dark:border-slate-700 dark:bg-slate-800">
      {(title || actions) && (
        <div className="mb-3 flex items-center justify-between gap-2">
          <h2 className="text-base font-semibold">{title}</h2>
          {actions}
        </div>
      )}
      {children}
    </section>
  )
}
EOF

w frontend/src/components/DataTable.tsx <<'EOF'
import type { ReactNode } from 'react'

export interface Column<T> {
  key: string
  header: string
  cell: (row: T) => ReactNode
  align?: 'left' | 'right'
}

interface Props<T> {
  columns: Column<T>[]
  rows: T[]
  rowKey: (row: T, index: number) => string
  empty?: ReactNode
}

export function DataTable<T>({ columns, rows, rowKey, empty }: Props<T>) {
  if (rows.length === 0 && empty) return <>{empty}</>
  return (
    <div className="overflow-x-auto">
      <table className="w-full text-left text-sm">
        <thead>
          <tr className="border-b border-slate-200 dark:border-slate-700">
            {columns.map((c) => (
              <th key={c.key} className={`px-2 py-1 font-medium ${c.align === 'right' ? 'text-right' : ''}`}>
                {c.header}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {rows.map((r, i) => (
            <tr key={rowKey(r, i)} className="border-b border-slate-100 dark:border-slate-700/50">
              {columns.map((c) => (
                <td key={c.key} className={`px-2 py-1 align-top ${c.align === 'right' ? 'text-right' : ''}`}>
                  {c.cell(r)}
                </td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  )
}
EOF

w frontend/src/components/EstimateBadge.tsx <<'EOF'
// Forma di `Estimate` (17.5.4). Se status = insufficient mostra solo n.
export interface EstimateLike {
  mean?: number | null
  lo80?: number | null
  hi80?: number | null
  n: number
  status?: string
}

const fmt = (x: number, digits: number) => x.toLocaleString('it-IT', { maximumFractionDigits: digits })

export function EstimateBadge({ estimate, unit = '', digits = 1 }: { estimate: EstimateLike; unit?: string; digits?: number }) {
  const { mean, lo80, hi80, n, status } = estimate
  if (status === 'insufficient' || mean == null) {
    return <span className="text-sm text-slate-500 dark:text-slate-400">dati insufficienti (n = {n})</span>
  }
  const range = lo80 != null && hi80 != null ? ` [${fmt(lo80, digits)} – ${fmt(hi80, digits)}]` : ''
  return (
    <span className="inline-flex items-baseline gap-1 text-sm" title="Media, intervallo credibile 80%, osservazioni usate">
      <strong>{fmt(mean, digits)}{unit}</strong>
      <span className="text-slate-500 dark:text-slate-400">{range} n = {n}</span>
    </span>
  )
}
EOF

w frontend/src/components/EmptyState.tsx <<'EOF'
import type { ReactNode } from 'react'

/** Al posto di grafici vuoti: spiega cosa registrare perché la pagina si riempia (12.2). */
export function EmptyState({ title, children, action }: { title: string; children?: ReactNode; action?: ReactNode }) {
  return (
    <div className="rounded-lg border border-dashed border-slate-300 p-6 text-center dark:border-slate-600">
      <h3 className="font-medium">{title}</h3>
      {children && <div className="mx-auto mt-2 max-w-prose text-sm text-slate-600 dark:text-slate-400">{children}</div>}
      {action && <div className="mt-3">{action}</div>}
    </div>
  )
}
EOF

w frontend/src/components/configCodec.ts <<'EOF'
// Conversione valore ⇄ bozza (stato dei campi del form) per i tipi dei moduli.
import type { FieldDef, Scalar } from '../api/configSchema'
import { isRec } from '../api/shape'

export type Draft = string | boolean | string[] | Array<[string, string]>
export type Parsed = { ok: true; value: unknown } | { ok: false; error: string }
const ok = (value: unknown): Parsed => ({ ok: true, value })
const bad = (error: string): Parsed => ({ ok: false, error })

export function toDraft(f: FieldDef, v: unknown): Draft {
  if (f.kind === 'bool') return v === true
  if (f.kind === 'list') {
    const a = Array.isArray(v) ? v.map(String) : []
    if (f.widget === 'weekdays') return Array.from({ length: 7 }, (_, i) => a[i] ?? '')
    return a.join(', ')
  }
  if (f.kind === 'map') return isRec(v) ? Object.entries(v).map(([k, x]): [string, string] => [k, String(x)]) : []
  return v == null ? '' : String(v)
}

function scalar(kind: Scalar, s: string): Parsed {
  const t = s.trim()
  if (kind === 'string') return ok(s)
  if (kind === 'bool') return ok(t.toLowerCase() === 'true' || t === '1')
  if (t === '') return bad('Valore obbligatorio')
  const n = Number(t.replace(',', '.'))
  if (!Number.isFinite(n)) return bad('Inserisci un numero')
  if (kind === 'int' && !Number.isInteger(n)) return bad('Serve un numero intero')
  return ok(n)
}

function all(kind: Scalar, items: string[], msg: string): Parsed {
  const out: unknown[] = []
  for (const s of items) {
    const r = scalar(kind, s)
    if (!r.ok) return bad(msg)
    out.push(r.value)
  }
  return ok(out)
}

export function fromDraft(f: FieldDef, d: Draft): Parsed {
  if (f.kind === 'bool') return ok(d === true)
  if (f.kind === 'list') {
    if (f.widget === 'weekdays') return all(f.itemKind, d as string[], 'Compila tutti i giorni con un numero')
    const parts = String(d).split(',').map((x) => x.trim()).filter(Boolean)
    if (parts.length === 0 && f.nullable) return ok(null)
    return all(f.itemKind, parts, 'Ogni voce deve essere del tipo richiesto')
  }
  if (f.kind === 'map') {
    const out: Record<string, unknown> = {}
    for (const [k, s] of d as Array<[string, string]>) {
      if (k.trim() === '') continue
      if (k in out) return bad(`Chiave duplicata: ${k}`)
      const r = scalar(f.itemKind, s)
      if (!r.ok) return bad(`${k}: ${r.error}`)
      out[k] = r.value
    }
    return ok(out)
  }
  const s = String(d)
  if (s.trim() === '' && f.nullable) return ok(null)
  return scalar(f.kind, s)
}

/** Firma stabile (chiavi ordinate) per confrontare valori. */
export const sig = (v: unknown): string =>
  JSON.stringify(v, (_k, x: unknown) => (isRec(x) ? Object.fromEntries(Object.entries(x).sort(([a], [b]) => (a < b ? -1 : 1))) : x)) ?? 'undefined'
EOF

w frontend/src/components/ConfigField.tsx <<'EOF'
import type { FieldDef } from '../api/configSchema'
import type { Draft } from './configCodec'
import { btnCls, inputCls } from './ui'

const DAYS = ['Lun', 'Mar', 'Mer', 'Gio', 'Ven', 'Sab', 'Dom']
const dayLabel = (k: string): string => {
  const n = Number(k)
  return k.trim() !== '' && Number.isInteger(n) && n >= 0 && n <= 6 ? (DAYS[n] ?? k) : k
}

interface Props {
  def: FieldDef
  draft: Draft
  onChange: (d: Draft) => void
  error?: string
}

function Scalar({ def, id, draft, onChange }: Omit<Props, 'error'> & { id: string }) {
  if (def.kind === 'bool')
    return <input id={id} type="checkbox" checked={draft === true} onChange={(e) => onChange(e.target.checked)} />
  const v = String(draft)
  if (def.options)
    return (
      <select id={id} className={inputCls} value={v} onChange={(e) => onChange(e.target.value)}>
        {def.nullable && <option value="">non impostato</option>}
        {def.options.map((o) => <option key={o} value={o}>{o}</option>)}
      </select>
    )
  if (def.kind === 'int' || def.kind === 'float')
    return (
      <input id={id} type="number" inputMode="decimal" step={def.kind === 'int' ? 1 : 'any'} className={inputCls}
        placeholder={def.nullable ? 'non impostato' : undefined} value={v} onChange={(e) => onChange(e.target.value)} />
    )
  return <input id={id} type={def.sensitive ? 'password' : 'text'} className={inputCls} value={v} onChange={(e) => onChange(e.target.value)} />
}

function Weekdays({ def, draft, onChange }: Omit<Props, 'error'>) {
  const vals = draft as string[]
  return (
    <div className="grid grid-cols-7 gap-1">
      {vals.map((v, i) => (
        <label key={i} className="flex flex-col text-xs">
          {DAYS[i]}
          <input type="number" step="any" className={inputCls} value={v}
            onChange={(e) => onChange(vals.map((x, j) => (j === i ? e.target.value : x)))} />
        </label>
      ))}
      <span className="sr-only">{def.label}</span>
    </div>
  )
}

function MapRows({ def, draft, onChange }: Omit<Props, 'error'>) {
  const rows = draft as Array<[string, string]>
  const fixed = def.widget === 'weekdays'
  const numeric = def.itemKind === 'int' || def.itemKind === 'float'
  const set = (i: number, k: string, v: string) => onChange(rows.map((r, j): [string, string] => (j === i ? [k, v] : r)))
  return (
    <div className="space-y-1">
      {rows.map(([k, v], i) => (
        <div key={i} className="flex items-center gap-2">
          {fixed ? <span className="w-12 text-xs">{dayLabel(k)}</span> : (
            <input aria-label="Chiave" className={inputCls} value={k} onChange={(e) => set(i, e.target.value, v)} />
          )}
          <input aria-label={`Valore ${k}`} type={numeric ? 'number' : 'text'} step="any" className={inputCls} value={v}
            onChange={(e) => set(i, k, e.target.value)} />
          {!fixed && <button type="button" className={btnCls} aria-label={`Rimuovi ${k}`} onClick={() => onChange(rows.filter((_, j) => j !== i))}>✕</button>}
        </div>
      ))}
      {!fixed && <button type="button" className={btnCls} onClick={() => onChange([...rows, ['', '']])}>+ Aggiungi voce</button>}
    </div>
  )
}

export function ConfigField({ def, draft, onChange, error }: Props) {
  const id = `cfg-${def.key}`
  const title = def.unit ? `${def.label} (${def.unit})` : def.label
  const badge = def.dangerous && <span className="ml-2 rounded bg-amber-100 px-1 text-xs text-amber-800 dark:bg-amber-900 dark:text-amber-200">sensibile</span>
  const grouped = def.kind === 'map' || (def.kind === 'list' && def.widget === 'weekdays')
  return (
    <div className="space-y-1">
      {def.kind === 'bool' ? (
        <label className="flex items-center gap-2 text-sm font-medium">
          <Scalar def={def} id={id} draft={draft} onChange={onChange} />
          {title}{badge}
        </label>
      ) : grouped ? (
        <fieldset className="space-y-1">
          <legend className="text-sm font-medium">{title}{badge}</legend>
          {def.kind === 'map' ? <MapRows def={def} draft={draft} onChange={onChange} /> : <Weekdays def={def} draft={draft} onChange={onChange} />}
        </fieldset>
      ) : (
        <>
          <label htmlFor={id} className="block text-sm font-medium">{title}{badge}</label>
          {def.kind === 'list' ? (
            <input id={id} className={inputCls} placeholder="valori separati da virgola" value={String(draft)} onChange={(e) => onChange(e.target.value)} />
          ) : (
            <Scalar def={def} id={id} draft={draft} onChange={onChange} />
          )}
        </>
      )}
      {def.nullable && draft === '' && <p className="text-xs text-slate-500 dark:text-slate-400">non impostato</p>}
      {def.help && <p className="text-xs text-slate-500 dark:text-slate-400">{def.help}</p>}
      {error && <p role="alert" className="text-sm text-red-600 dark:text-red-400">{error}</p>}
    </div>
  )
}
EOF

w frontend/src/components/ConfigForm.tsx <<'EOF'
import { useEffect, useRef, useState, type FormEvent } from 'react'
import { ApiError } from '../api/client'
import type { FieldDef } from '../api/configSchema'
import { ConfigField } from './ConfigField'
import { fromDraft, sig, toDraft, type Draft } from './configCodec'
import { btnPrimary, inputCls } from './ui'

export interface ConfigFormProps {
  fields: FieldDef[]
  values: Record<string, unknown>
  /** Salva una chiave (PUT /api/config/{key}); deve lanciare ApiError se il backend rifiuta. */
  onSave: (key: string, value: unknown, reason: string, confirm: boolean) => Promise<unknown>
  disabled?: boolean
}

function fieldMessage(e: unknown): string {
  if (!(e instanceof ApiError)) return 'Errore imprevisto durante il salvataggio.'
  if (e.fields['value']) return e.fields['value']
  const nested = Object.entries(e.fields).find(([k]) => k.startsWith('value.'))
  return nested ? `${nested[0].slice(6)}: ${nested[1]}` : e.message
}

export function ConfigForm({ fields, values, onSave, disabled }: ConfigFormProps) {
  const current = (f: FieldDef): unknown => (f.key in values ? values[f.key] : f.default ?? null)
  const [drafts, setDrafts] = useState<Record<string, Draft>>(() =>
    Object.fromEntries(fields.map((f) => [f.key, toDraft(f, current(f))])))
  const [errors, setErrors] = useState<Record<string, string>>({})
  const [reason, setReason] = useState('')
  const [reasonError, setReasonError] = useState('')
  const [confirm, setConfirm] = useState(false)
  const [busy, setBusy] = useState(false)
  const [status, setStatus] = useState('')
  const seen = useRef<Record<string, string>>(Object.fromEntries(fields.map((f) => [f.key, sig(current(f))])))

  // Quando un valore salvato cambia (salvataggio, ripristino) riallinea solo quel campo.
  useEffect(() => {
    const fresh: Record<string, Draft> = {}
    for (const f of fields) {
      const s = sig(current(f))
      if (seen.current[f.key] !== s) {
        seen.current[f.key] = s
        fresh[f.key] = toDraft(f, current(f))
      }
    }
    if (Object.keys(fresh).length > 0) setDrafts((d) => ({ ...d, ...fresh }))
  })

  const change = (f: FieldDef, d: Draft) => {
    setDrafts((p) => ({ ...p, [f.key]: d }))
    setErrors((p) => {
      const n = { ...p }
      delete n[f.key]
      return n
    })
    setStatus('')
  }

  async function submit(ev: FormEvent) {
    ev.preventDefault()
    const errs: Record<string, string> = {}
    const changes: Array<{ f: FieldDef; value: unknown }> = []
    for (const f of fields) {
      const r = fromDraft(f, drafts[f.key] ?? '')
      if (!r.ok) errs[f.key] = r.error
      else if (sig(r.value) !== sig(current(f))) changes.push({ f, value: r.value })
    }
    if (changes.length === 0 && Object.keys(errs).length === 0) return setStatus('Nessuna modifica da salvare.')
    const noReason = reason.trim() === ''
    setReasonError(noReason ? 'Indica il motivo della modifica.' : '')
    if (!confirm) for (const c of changes) if (c.f.dangerous) errs[c.f.key] = 'Conferma la modifica spuntando la casella in fondo.'
    setErrors(errs)
    if (noReason || Object.keys(errs).length > 0) return
    setBusy(true)
    const failed: Record<string, string> = {}
    for (const { f, value } of changes) {
      try {
        await onSave(f.key, value, reason.trim(), confirm)
      } catch (e) {
        failed[f.key] = fieldMessage(e)
      }
    }
    setBusy(false)
    setErrors(failed)
    const nFail = Object.keys(failed).length
    const nOk = changes.length - nFail
    if (nFail === 0) {
      setReason('')
      setConfirm(false)
    }
    setStatus(`${nOk} ${nOk === 1 ? 'parametro salvato' : 'parametri salvati'}${nFail ? `, ${nFail} non salvati` : ''}.`)
  }

  const groups = fields.reduce<Record<string, FieldDef[]>>((acc, f) => {
    ;(acc[f.group] ??= []).push(f)
    return acc
  }, {})
  const needsConfirm = fields.some((f) => f.dangerous)

  return (
    <form onSubmit={submit} className="space-y-4" noValidate>
      {Object.entries(groups).map(([g, fs]) => (
        <fieldset key={g} className="space-y-3">
          <legend className="text-xs font-semibold uppercase tracking-wide text-slate-500 dark:text-slate-400">{g}</legend>
          {fs.map((f) => (
            <ConfigField key={f.key} def={f} draft={drafts[f.key] ?? ''} onChange={(d) => change(f, d)} error={errors[f.key]} />
          ))}
        </fieldset>
      ))}
      <div className="space-y-2 border-t border-slate-200 pt-3 dark:border-slate-700">
        <label htmlFor={`reason-${fields[0]?.key ?? 'x'}`} className="block text-sm font-medium">Motivo della modifica</label>
        <input id={`reason-${fields[0]?.key ?? 'x'}`} className={inputCls} value={reason} onChange={(e) => setReason(e.target.value)} />
        {reasonError && <p role="alert" className="text-sm text-red-600 dark:text-red-400">{reasonError}</p>}
        {needsConfirm && (
          <label className="flex items-center gap-2 text-sm">
            <input type="checkbox" checked={confirm} onChange={(e) => setConfirm(e.target.checked)} />
            Confermo la modifica dei parametri sensibili
          </label>
        )}
        <div className="flex items-center gap-3">
          <button type="submit" className={btnPrimary} disabled={busy || disabled}>Salva modifiche</button>
          {status && <span role="status" className="text-sm">{status}</span>}
        </div>
      </div>
    </form>
  )
}
EOF

w frontend/src/components/ConfigForm.test.tsx <<'EOF'
import { render, screen } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { describe, expect, it, vi } from 'vitest'
import { ApiError } from '../api/client'
import type { FieldDef } from '../api/configSchema'
import { ConfigForm } from './ConfigForm'

const mk = (o: Partial<FieldDef>): FieldDef => ({
  key: 'M00.x', module: 'M00', label: 'Campo', group: 'Generale', unit: '', help: '', kind: 'float', itemKind: 'float',
  options: null, nullable: false, widget: '', dangerous: false, sensitive: false, default: null, ...o,
})
const optional = mk({ key: 'M09_fiscal.manual_cap', label: 'Tetto manuale', nullable: true })
const hours = mk({ key: 'M08_capacity.hours_per_video', label: 'Ore per video', default: 6 })

async function fill(label: string, text: string, reason?: string) {
  const user = userEvent.setup()
  const input = screen.getByLabelText(label)
  await user.clear(input)
  await user.type(input, text)
  if (reason) await user.type(screen.getByLabelText('Motivo della modifica'), reason)
  await user.click(screen.getByRole('button', { name: 'Salva modifiche' }))
}

describe('ConfigForm', () => {
  it('mostra «non impostato» per un parametro None e lo invia con il motivo', async () => {
    const onSave = vi.fn().mockResolvedValue(undefined)
    render(<ConfigForm fields={[optional]} values={{ [optional.key]: null }} onSave={onSave} />)
    expect(screen.getByText('non impostato')).toBeTruthy()
    expect((screen.getByLabelText('Tetto manuale') as HTMLInputElement).value).toBe('')
    await fill('Tetto manuale', '5', 'taratura')
    expect(onSave).toHaveBeenCalledWith(optional.key, 5, 'taratura', false)
  })

  it('mostra sul campo l’errore 422 del backend', async () => {
    const onSave = vi.fn().mockRejectedValue(new ApiError(422, 'Dati non validi', { value: 'Deve essere al massimo 40' }))
    render(<ConfigForm fields={[hours]} values={{ [hours.key]: 6 }} onSave={onSave} />)
    await fill('Ore per video', '99', 'prova')
    expect(await screen.findByText('Deve essere al massimo 40')).toBeTruthy()
  })

  it('non invia senza motivo', async () => {
    const onSave = vi.fn()
    render(<ConfigForm fields={[hours]} values={{ [hours.key]: 6 }} onSave={onSave} />)
    await fill('Ore per video', '8')
    expect(await screen.findByText('Indica il motivo della modifica.')).toBeTruthy()
    expect(onSave).not.toHaveBeenCalled()
  })
})
EOF

# FINE SCRIPT