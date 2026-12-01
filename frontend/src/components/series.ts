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
