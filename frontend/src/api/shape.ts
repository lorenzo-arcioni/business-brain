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
  old: unknown
  reason: string
  at: string
}

export const parseHistory = (raw: unknown): HistoryRow[] =>
  listOf(raw, 'items', 'history').map((r) => ({
    key: str(r['key']),
    version: typeof r['config_version'] === 'number' ? r['config_version'] : null,
    value: r['new_value'] ?? null,
    old: r['old_value'] ?? null,
    reason: str(r['reason']),
    at: ['created_at', 'changed_at', 'updated_at', 'ts', 'at'].map((k) => str(r[k])).find(Boolean) ?? '',
  }))
