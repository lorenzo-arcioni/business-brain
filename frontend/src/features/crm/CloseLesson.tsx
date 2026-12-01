import { useState, type FormEvent } from 'react'
import type { Schemas } from '../../api/client'
import { btnPrimary, inputCls } from '../../components/ui'

export type Outcome = Schemas['CloseIn']['outcomes'][string]
const OPTIONS: Array<[Outcome, string]> = [['attended', 'Presente'], ['no_show', 'Assente senza avviso'], ['cancelled', 'Annullata']]

interface Props {
  participants: Array<{ id: string; label: string }>
  onSubmit: (outcomes: Record<string, Outcome>) => void
  busy?: boolean
}

/** Chiusura lezione: l'invio resta bloccato finché ogni partecipante ha un esito. */
export function CloseLesson({ participants, onSubmit, busy }: Props) {
  const [sel, setSel] = useState<Record<string, string>>({})
  const [err, setErr] = useState('')

  function submit(e: FormEvent) {
    e.preventDefault()
    if (participants.length === 0) return setErr('La lezione non ha partecipanti: aggiungili prima di chiuderla.')
    if (participants.some((p) => !sel[p.id])) return setErr('Indica l’esito di ogni partecipante.')
    setErr('')
    onSubmit(sel as Record<string, Outcome>)
  }

  return (
    <form onSubmit={submit} className="space-y-2" noValidate>
      {participants.map((p) => (
        <div key={p.id} className="flex items-center gap-2 text-sm">
          <span className="w-32 truncate">{p.label}</span>
          <select aria-label={p.label} className={inputCls} value={sel[p.id] ?? ''} onChange={(e) => setSel({ ...sel, [p.id]: e.target.value })}>
            <option value="">— scegli l’esito —</option>
            {OPTIONS.map(([v, l]) => <option key={v} value={v}>{l}</option>)}
          </select>
        </div>
      ))}
      {err && <p role="alert" className="text-sm text-red-600 dark:text-red-400">{err}</p>}
      <button type="submit" className={btnPrimary} disabled={busy}>Chiudi lezione</button>
    </form>
  )
}
