import { useState } from 'react'
import type { Schemas } from '../../api/client'
import { useTaxonomies } from '../../api/hooks'
import { useSend } from '../../api/queries'
import { Card } from '../../components/Card'
import { Field } from '../../components/Field'
import { btnCls, btnPrimary, ErrorLine, inputCls } from '../../components/ui'
import { useStudents } from './useCrm'

export function LessonForm({ onDone }: { onDone: () => void }) {
  const { options } = useStudents()
  const segments = useTaxonomies('segment')
  const formats = useTaxonomies('lesson_format')
  const create = useSend('POST', '/api/M02_crm/lessons')
  const [startsAt, setStartsAt] = useState('')
  const [duration, setDuration] = useState('60')
  const [segment, setSegment] = useState('')
  const [format, setFormat] = useState('')
  const [topic, setTopic] = useState('')
  const [parts, setParts] = useState<Array<{ student: string; price: string }>>([{ student: '', price: '' }])
  const [err, setErr] = useState('')

  function submit(e: React.FormEvent) {
    e.preventDefault()
    const chosen = parts.filter((p) => p.student)
    if (!startsAt || !segment || !format) return setErr('Compila data e ora, segmento e formato.')
    if (chosen.some((p) => !Number.isFinite(Number(p.price.replace(',', '.'))) || p.price.trim() === '')) return setErr('Indica il prezzo di ogni partecipante.')
    setErr('')
    const body: Schemas['LessonIn'] = {
      starts_at: new Date(startsAt).toISOString(), duration_min: Number(duration), segment_code: segment, format_code: format,
      topic: topic.trim() || null, participants: chosen.map((p) => ({ student_id: p.student, price_eur: Number(p.price.replace(',', '.')) })),
    }
    create.mutate({ body }, { onSuccess: onDone })
  }

  return (
    <Card title="Nuova lezione">
      <form onSubmit={submit} className="space-y-3" noValidate>
        <div className="grid gap-2 sm:grid-cols-2">
          <Field label="Data e ora"><input type="datetime-local" className={inputCls} value={startsAt} onChange={(e) => setStartsAt(e.target.value)} /></Field>
          <Field label="Durata (minuti)"><input type="number" min="15" step="15" className={inputCls} value={duration} onChange={(e) => setDuration(e.target.value)} /></Field>
          <Field label="Segmento"><select className={inputCls} value={segment} onChange={(e) => setSegment(e.target.value)}><option value="">scegli…</option>{segments.data?.map((s) => <option key={s.code} value={s.code}>{s.label}</option>)}</select></Field>
          <Field label="Formato"><select className={inputCls} value={format} onChange={(e) => setFormat(e.target.value)}><option value="">scegli…</option>{formats.data?.map((s) => <option key={s.code} value={s.code}>{s.label}</option>)}</select></Field>
        </div>
        <Field label="Argomento"><input className={inputCls} value={topic} onChange={(e) => setTopic(e.target.value)} /></Field>
        <fieldset className="space-y-2">
          <legend className="text-sm font-medium">Partecipanti e prezzi</legend>
          {parts.map((p, i) => (
            <div key={i} className="flex gap-2">
              <select aria-label="Studente" className={inputCls} value={p.student} onChange={(e) => setParts(parts.map((x, j) => (j === i ? { ...x, student: e.target.value } : x)))}>
                <option value="">studente…</option>{options.map((o) => <option key={o.id} value={o.id}>{o.label}</option>)}
              </select>
              <input aria-label="Prezzo in euro" type="number" min="0" step="0.5" placeholder="€" className={inputCls} value={p.price} onChange={(e) => setParts(parts.map((x, j) => (j === i ? { ...x, price: e.target.value } : x)))} />
              <button type="button" className={btnCls} aria-label="Rimuovi partecipante" onClick={() => setParts(parts.filter((_, j) => j !== i))}>✕</button>
            </div>
          ))}
          <button type="button" className={btnCls} onClick={() => setParts([...parts, { student: '', price: '' }])}>+ Partecipante</button>
        </fieldset>
        {err && <p role="alert" className="text-sm text-red-600 dark:text-red-400">{err}</p>}
        <ErrorLine error={create.error} />
        <div className="flex gap-2"><button className={btnPrimary} disabled={create.isPending}>Crea lezione</button><button type="button" className={btnCls} onClick={onDone}>Annulla</button></div>
      </form>
    </Card>
  )
}
