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
  v == null || (Array.isArray(v) && v.length === 0) ||
  (isRec(v) && Object.entries(v).every(([k, x]) => HIDDEN.has(k) || isEmptyData(x)))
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
