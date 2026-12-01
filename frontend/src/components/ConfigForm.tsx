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
