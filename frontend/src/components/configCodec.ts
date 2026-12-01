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
