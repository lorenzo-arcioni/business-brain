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
