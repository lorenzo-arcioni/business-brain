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
      for (const [pk, pv] of Object.entries(sub)) out.push(buildField(`${k}.${pk}`, pv, node))
    } else {
      out.push(buildField(k, v, raw))
    }
  }
  return out
}
