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
