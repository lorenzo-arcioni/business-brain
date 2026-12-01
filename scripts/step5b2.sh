#!/usr/bin/env bash
# Passo 5b (2/2): Studenti, Lead, Domanda, Fisco, Journal, tassonomie e import, decisioni.
set -euo pipefail
cd "$(dirname "$0")/.."
w() { local f="$1"; if [[ -e "$f" && "${FORCE:-0}" != 1 ]]; then echo "SALTATO (esiste): $f"; cat >/dev/null; return; fi; mkdir -p "$(dirname "$f")"; cat >"$f"; echo "scritto: $f"; }

w frontend/src/features/crm/useCrm.ts <<'EOF'
import { useGet } from '../../api/queries'
import { labelOf, rowsOf } from '../../api/records'
import { str } from '../../api/shape'

export interface Opt { id: string; label: string }

export function usePeople(): Opt[] {
  const q = useGet('/api/M02_crm/people')
  return rowsOf(q.data).map((p) => ({ id: str(p['id']), label: labelOf(p) }))
}

export function useStudents() {
  const students = useGet('/api/M02_crm/students')
  const people = new Map(usePeople().map((p) => [p.id, p.label]))
  const options: Opt[] = rowsOf(students.data).map((s) => ({ id: str(s['id']), label: people.get(str(s['person_id'])) ?? labelOf(s) }))
  return { options, names: new Map(options.map((o) => [o.id, o.label])), rows: rowsOf(students.data), query: students }
}
EOF

w frontend/src/features/crm/CloseLesson.tsx <<'EOF'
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
EOF

w frontend/src/features/crm/CloseLesson.test.tsx <<'EOF'
import { render, screen } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { describe, expect, it, vi } from 'vitest'
import { CloseLesson } from './CloseLesson'

const parts = [{ id: 'a', label: 'Anna' }, { id: 'b', label: 'Marco' }]

describe('CloseLesson', () => {
  it('blocca l’invio senza esiti', async () => {
    const onSubmit = vi.fn()
    render(<CloseLesson participants={parts} onSubmit={onSubmit} />)
    await userEvent.setup().click(screen.getByRole('button', { name: 'Chiudi lezione' }))
    expect(onSubmit).not.toHaveBeenCalled()
    expect(await screen.findByText('Indica l’esito di ogni partecipante.')).toBeTruthy()
  })

  it('invia gli esiti per ogni partecipante', async () => {
    const onSubmit = vi.fn()
    const user = userEvent.setup()
    render(<CloseLesson participants={parts} onSubmit={onSubmit} />)
    await user.selectOptions(screen.getByLabelText('Anna'), 'attended')
    await user.selectOptions(screen.getByLabelText('Marco'), 'no_show')
    await user.click(screen.getByRole('button', { name: 'Chiudi lezione' }))
    expect(onSubmit).toHaveBeenCalledWith({ a: 'attended', b: 'no_show' })
  })
})
EOF

w frontend/src/features/crm/StudentsList.tsx <<'EOF'
import { useState } from 'react'
import type { Schemas } from '../../api/client'
import { useTaxonomies } from '../../api/hooks'
import { useSend } from '../../api/queries'
import { fmtDate } from '../../api/records'
import { str } from '../../api/shape'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { EmptyState } from '../../components/EmptyState'
import { Field } from '../../components/Field'
import { btnPrimary, ErrorLine, inputCls } from '../../components/ui'
import { usePeople, useStudents } from './useCrm'

export function StudentsList() {
  const { rows, names, query } = useStudents()
  const people = usePeople()
  const segments = useTaxonomies('segment')
  const addPerson = useSend('POST', '/api/M02_crm/people')
  const addStudent = useSend('POST', '/api/M02_crm/students')
  const [name, setName] = useState('')
  const [minor, setMinor] = useState(false)
  const [consent, setConsent] = useState(false)
  const [person, setPerson] = useState('')
  const [segment, setSegment] = useState('')
  const [level, setLevel] = useState('')

  return (
    <div className="space-y-4">
      <Card title="Studenti">
        <ErrorLine error={query.error} />
        <DataTable rows={rows} rowKey={(r) => str(r['id'])}
          empty={<EmptyState title="Nessuno studente">Registra una persona e poi uno studente con il suo segmento; le lezioni e i pagamenti si collegano agli studenti.</EmptyState>}
          columns={[
            { key: 'n', header: 'Studente', cell: (r) => names.get(str(r['id'])) ?? str(r['id']).slice(0, 8) },
            { key: 's', header: 'Segmento', cell: (r) => str(r['segment_code'], '—') },
            { key: 'l', header: 'Livello', cell: (r) => str(r['level'], '—') },
            { key: 'a', header: 'Attivo', cell: (r) => (r['active'] === false ? 'no' : 'sì') },
            { key: 'f', header: 'Prima lezione', cell: (r) => fmtDate(r['first_lesson_on']) },
          ]} />
      </Card>
      <div className="grid gap-4 md:grid-cols-2">
        <Card title="Nuova persona">
          <form className="space-y-2" onSubmit={(e) => {
            e.preventDefault()
            const body: Schemas['PersonIn'] = { name: name.trim() || null, is_minor: minor, guardian_consent: consent }
            addPerson.mutate({ body }, { onSuccess: () => { setName(''); setMinor(false); setConsent(false) } })
          }}>
            <Field label="Nome (resta cifrato)"><input className={inputCls} value={name} onChange={(e) => setName(e.target.value)} /></Field>
            <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={minor} onChange={(e) => setMinor(e.target.checked)} />Minorenne</label>
            {minor && <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={consent} onChange={(e) => setConsent(e.target.checked)} />Consenso del genitore o tutore</label>}
            <button className={btnPrimary} disabled={addPerson.isPending}>Aggiungi persona</button>
            <ErrorLine error={addPerson.error} />
          </form>
        </Card>
        <Card title="Nuovo studente">
          <form className="space-y-2" onSubmit={(e) => {
            e.preventDefault()
            if (!person || !segment) return
            const body: Schemas['StudentIn'] = { person_id: person, segment_code: segment, level: level.trim() || null }
            addStudent.mutate({ body }, { onSuccess: () => { setPerson(''); setLevel('') } })
          }}>
            <Field label="Persona"><select required className={inputCls} value={person} onChange={(e) => setPerson(e.target.value)}><option value="">scegli…</option>{people.map((p) => <option key={p.id} value={p.id}>{p.label}</option>)}</select></Field>
            <Field label="Segmento"><select required className={inputCls} value={segment} onChange={(e) => setSegment(e.target.value)}><option value="">scegli…</option>{segments.data?.map((s) => <option key={s.code} value={s.code}>{s.label}</option>)}</select></Field>
            <Field label="Livello"><input className={inputCls} value={level} onChange={(e) => setLevel(e.target.value)} /></Field>
            <button className={btnPrimary} disabled={addStudent.isPending}>Aggiungi studente</button>
            <ErrorLine error={addStudent.error} />
          </form>
        </Card>
      </div>
    </div>
  )
}
EOF

w frontend/src/features/crm/LessonForm.tsx <<'EOF'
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
EOF

w frontend/src/features/crm/LessonsPanel.tsx <<'EOF'
import { useState } from 'react'
import type { Schemas } from '../../api/client'
import { useGet, useSend } from '../../api/queries'
import { addDays, eur, mondayOf, rowsOf, ymd } from '../../api/records'
import { str, type Rec } from '../../api/shape'
import { Card } from '../../components/Card'
import { EmptyState } from '../../components/EmptyState'
import { btnCls, ErrorLine } from '../../components/ui'
import { CloseLesson, type Outcome } from './CloseLesson'
import { LessonForm } from './LessonForm'
import { useStudents } from './useCrm'

const DONE = ['closed', 'cancelled', 'done', 'completed', 'chiusa', 'annullata']
const DAYS = ['Lunedì', 'Martedì', 'Mercoledì', 'Giovedì', 'Venerdì', 'Sabato', 'Domenica']

function LessonItem({ lesson, names }: { lesson: Rec; names: Map<string, string> }) {
  const id = str(lesson['id'])
  const [closing, setClosing] = useState(false)
  const close = useSend('POST', '/api/M02_crm/lessons/{lesson_id}/close')
  const cancel = useSend('POST', '/api/M02_crm/lessons/{lesson_id}/cancel')
  const parts = rowsOf(lesson['participants']).map((p) => ({ id: str(p['student_id']), label: names.get(str(p['student_id'])) ?? str(p['student_id']).slice(0, 8), price: p['price_eur'] }))
  const status = str(lesson['status'])
  const time = new Date(str(lesson['starts_at'])).toLocaleTimeString('it-IT', { hour: '2-digit', minute: '2-digit' })
  const doCancel = (by: Schemas['CancelIn']['cancelled_by']) => {
    if (window.confirm('Annullare la lezione?')) cancel.mutate({ params: { lesson_id: id }, body: { cancelled_by: by } })
  }
  return (
    <li className="space-y-1 rounded border border-slate-200 p-2 text-sm dark:border-slate-700">
      <div><strong>{time}</strong> · {str(lesson['duration_min'])} min · {str(lesson['segment_code'])} · {str(lesson['format_code'])}{lesson['topic'] ? ` · ${str(lesson['topic'])}` : ''} <span className="opacity-70">({status || '—'})</span></div>
      <div className="text-xs opacity-80">{parts.length === 0 ? 'Nessun partecipante' : parts.map((p) => `${p.label} (${eur(p.price)})`).join(', ')}</div>
      {!DONE.includes(status) && (
        <div className="flex flex-wrap gap-2">
          <button className={btnCls} onClick={() => setClosing(!closing)}>Chiudi…</button>
          <button className={btnCls} onClick={() => doCancel('student')}>Annulla (allievo)</button>
          <button className={btnCls} onClick={() => doCancel('teacher')}>Annulla (io)</button>
        </div>
      )}
      {closing && <CloseLesson participants={parts} busy={close.isPending}
        onSubmit={(outcomes: Record<string, Outcome>) => close.mutate({ params: { lesson_id: id }, body: { outcomes } satisfies Schemas['CloseIn'] }, { onSuccess: () => setClosing(false) })} />}
      <ErrorLine error={close.error ?? cancel.error} />
    </li>
  )
}

export function LessonsPanel() {
  const [week, setWeek] = useState(() => mondayOf(new Date()))
  const [creating, setCreating] = useState(false)
  const { names } = useStudents()
  const q = useGet('/api/M02_crm/lessons', { query: { from: ymd(week), to: ymd(addDays(week, 6)) } })
  const lessons = rowsOf(q.data)
  return (
    <div className="space-y-3">
      <div className="flex flex-wrap items-center gap-2">
        <button className={btnCls} onClick={() => setWeek(addDays(week, -7))}>← Precedente</button>
        <button className={btnCls} onClick={() => setWeek(mondayOf(new Date()))}>Questa settimana</button>
        <button className={btnCls} onClick={() => setWeek(addDays(week, 7))}>Successiva →</button>
        <span className="text-sm">Settimana dal {week.toLocaleDateString('it-IT')}</span>
        <button className={`${btnCls} ml-auto`} onClick={() => setCreating(!creating)}>+ Nuova lezione</button>
      </div>
      {creating && <LessonForm onDone={() => setCreating(false)} />}
      <ErrorLine error={q.error} />
      {!q.isLoading && lessons.length === 0 && <EmptyState title="Nessuna lezione in questa settimana">Crea una lezione con partecipanti e prezzi, oppure importa il calendario (ICS) da Impostazioni → Import.</EmptyState>}
      <div className="grid gap-3 md:grid-cols-2">
        {DAYS.map((label, i) => {
          const day = ymd(addDays(week, i))
          const items = lessons.filter((l) => ymd(new Date(str(l['starts_at']))) === day)
          return items.length === 0 ? null : (
            <Card key={day} title={`${label} ${addDays(week, i).toLocaleDateString('it-IT')}`}>
              <ul className="space-y-2">{items.map((l) => <LessonItem key={str(l['id'])} lesson={l} names={names} />)}</ul>
            </Card>
          )
        })}
      </div>
    </div>
  )
}
EOF

w frontend/src/features/crm/RequestsPanel.tsx <<'EOF'
import { useState } from 'react'
import type { Schemas } from '../../api/client'
import { useTaxonomies } from '../../api/hooks'
import { useGet, useSend } from '../../api/queries'
import { fmtDate, mondayOf, rowsOf, ymd } from '../../api/records'
import { str, type Rec } from '../../api/shape'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { EmptyState } from '../../components/EmptyState'
import { Field } from '../../components/Field'
import { btnCls, btnPrimary, ErrorLine, inputCls } from '../../components/ui'
import { usePeople } from './useCrm'

const RESOLVED = ['accepted', 'declined', 'expired']
type Res = Schemas['brain__modules__m02_crm__schemas__ResolveIn']

export function RequestsPanel() {
  const q = useGet('/api/M02_crm/requests')
  const people = usePeople()
  const names = new Map(people.map((p) => [p.id, p.label]))
  const reasons = useTaxonomies('decline_reason')
  const segments = useTaxonomies('segment')
  const resolve = useSend('POST', '/api/M02_crm/requests/{request_id}/resolve')
  const create = useSend('POST', '/api/M02_crm/requests')
  const [rejecting, setRejecting] = useState('')
  const [reason, setReason] = useState('')
  const [err, setErr] = useState('')
  const [person, setPerson] = useState('')
  const [segment, setSegment] = useState('')
  const [hours, setHours] = useState('1')
  const [weekOn, setWeekOn] = useState(() => ymd(mondayOf(new Date())))

  const accept = (id: string) => { const body: Res = { outcome: 'accepted' }; resolve.mutate({ params: { request_id: id }, body }) }
  const decline = (id: string) => {
    if (!reason) return setErr('Il motivo del rifiuto è obbligatorio.')
    setErr('')
    const body: Res = { outcome: 'declined', decline_reason_code: reason }
    resolve.mutate({ params: { request_id: id }, body }, { onSuccess: () => { setRejecting(''); setReason('') } })
  }

  return (
    <div className="space-y-4">
      <Card title="Richieste di lezione">
        <ErrorLine error={q.error ?? resolve.error} />
        <DataTable<Rec> rows={rowsOf(q.data)} rowKey={(r) => str(r['id'])}
          empty={<EmptyState title="Nessuna richiesta">Registra ogni richiesta di ore (persona, segmento, settimana): serve a stimare la domanda e il tasso di rifiuto.</EmptyState>}
          columns={[
            { key: 'p', header: 'Persona', cell: (r) => names.get(str(r['person_id'])) ?? str(r['person_id']).slice(0, 8) },
            { key: 's', header: 'Segmento', cell: (r) => str(r['segment_code']) },
            { key: 'h', header: 'Ore', cell: (r) => str(r['requested_hours']) },
            { key: 'w', header: 'Settimana', cell: (r) => fmtDate(r['requested_week']) },
            { key: 'o', header: 'Esito', cell: (r) => str(r['outcome'], 'in attesa') },
            { key: 'a', header: '', cell: (r) => {
              const id = str(r['id'])
              if (RESOLVED.includes(str(r['outcome']))) return null
              if (rejecting === id)
                return (
                  <div className="space-y-1">
                    <select aria-label="Motivo del rifiuto" className={inputCls} value={reason} onChange={(e) => setReason(e.target.value)}>
                      <option value="">motivo…</option>{reasons.data?.map((t) => <option key={t.code} value={t.code}>{t.label}</option>)}
                    </select>
                    {err && <p role="alert" className="text-xs text-red-600 dark:text-red-400">{err}</p>}
                    <div className="flex gap-1"><button className={btnCls} onClick={() => decline(id)}>Conferma rifiuto</button><button className={btnCls} onClick={() => setRejecting('')}>Indietro</button></div>
                  </div>
                )
              return <div className="flex gap-1"><button className={btnCls} onClick={() => accept(id)}>Accetta</button><button className={btnCls} onClick={() => { setRejecting(id); setErr('') }}>Rifiuta</button></div>
            } },
          ]} />
      </Card>
      <Card title="Nuova richiesta">
        <form className="grid gap-2 sm:grid-cols-4" onSubmit={(e) => {
          e.preventDefault()
          if (!person || !segment) return
          const body: Schemas['RequestIn'] = { person_id: person, segment_code: segment, requested_hours: Number(hours), requested_week: weekOn }
          create.mutate({ body })
        }}>
          <Field label="Persona"><select required className={inputCls} value={person} onChange={(e) => setPerson(e.target.value)}><option value="">scegli…</option>{people.map((p) => <option key={p.id} value={p.id}>{p.label}</option>)}</select></Field>
          <Field label="Segmento"><select required className={inputCls} value={segment} onChange={(e) => setSegment(e.target.value)}><option value="">scegli…</option>{segments.data?.map((s) => <option key={s.code} value={s.code}>{s.label}</option>)}</select></Field>
          <Field label="Ore richieste"><input type="number" min="0.25" step="0.25" className={inputCls} value={hours} onChange={(e) => setHours(e.target.value)} /></Field>
          <Field label="Settimana dal"><input type="date" className={inputCls} value={weekOn} onChange={(e) => setWeekOn(e.target.value)} /></Field>
          <div className="sm:col-span-4"><button className={btnPrimary} disabled={create.isPending}>Registra richiesta</button><ErrorLine error={create.error} /></div>
        </form>
      </Card>
    </div>
  )
}
EOF

w frontend/src/features/crm/MoneyPanel.tsx <<'EOF'
import { useState } from 'react'
import type { Schemas } from '../../api/client'
import { useGet, useSend } from '../../api/queries'
import { eur, fmtDate, rowsOf, ymd } from '../../api/records'
import { str, type Rec } from '../../api/shape'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { EmptyState } from '../../components/EmptyState'
import { Field } from '../../components/Field'
import { btnPrimary, ErrorLine, inputCls } from '../../components/ui'
import { useStudents } from './useCrm'

export function MoneyPanel() {
  const { options, names } = useStudents()
  const payments = useGet('/api/M02_crm/payments')
  const invoices = useGet('/api/M02_crm/invoices')
  const addPay = useSend('POST', '/api/M02_crm/payments')
  const addInv = useSend('POST', '/api/M02_crm/invoices')
  const [pStudent, setPStudent] = useState('')
  const [pDate, setPDate] = useState(() => ymd(new Date()))
  const [pAmount, setPAmount] = useState('')
  const [pMethod, setPMethod] = useState('')
  const [iNumber, setINumber] = useState('')
  const [iDate, setIDate] = useState(() => ymd(new Date()))
  const [iTotal, setITotal] = useState('')
  const [iStudent, setIStudent] = useState('')
  const who = (r: Rec) => names.get(str(r['student_id'])) ?? '—'

  return (
    <div className="space-y-4">
      <div className="grid gap-4 lg:grid-cols-2">
        <Card title="Pagamenti incassati">
          <ErrorLine error={payments.error} />
          <DataTable<Rec> rows={rowsOf(payments.data)} rowKey={(r, i) => str(r['id'], String(i))}
            empty={<EmptyState title="Nessun pagamento">Registra ogni incasso (data, importo, studente): è la base del tracker fiscale a criterio di cassa.</EmptyState>}
            columns={[
              { key: 'd', header: 'Data', cell: (r) => fmtDate(r['paid_on']) },
              { key: 's', header: 'Studente', cell: who },
              { key: 'a', header: 'Importo', align: 'right', cell: (r) => eur(r['amount_eur']) },
              { key: 'm', header: 'Metodo', cell: (r) => str(r['method'], '—') },
            ]} />
        </Card>
        <Card title="Fatture">
          <ErrorLine error={invoices.error} />
          <DataTable<Rec> rows={rowsOf(invoices.data)} rowKey={(r, i) => str(r['id'], String(i))}
            empty={<EmptyState title="Nessuna fattura">Registra le fatture emesse con numero, data e totale.</EmptyState>}
            columns={[
              { key: 'n', header: 'Numero', cell: (r) => str(r['number']) },
              { key: 'd', header: 'Emessa il', cell: (r) => fmtDate(r['issued_on']) },
              { key: 's', header: 'Studente', cell: who },
              { key: 't', header: 'Totale', align: 'right', cell: (r) => eur(r['total_eur']) },
            ]} />
        </Card>
      </div>
      <div className="grid gap-4 lg:grid-cols-2">
        <Card title="Nuovo pagamento">
          <form className="space-y-2" onSubmit={(e) => {
            e.preventDefault()
            const amount = Number(pAmount.replace(',', '.'))
            if (!pStudent || !(amount > 0)) return
            const body: Schemas['PaymentIn'] = { student_id: pStudent, paid_on: pDate, amount_eur: amount, method: pMethod.trim() || null }
            addPay.mutate({ body }, { onSuccess: () => { setPAmount(''); setPMethod('') } })
          }}>
            <Field label="Studente"><select required className={inputCls} value={pStudent} onChange={(e) => setPStudent(e.target.value)}><option value="">scegli…</option>{options.map((o) => <option key={o.id} value={o.id}>{o.label}</option>)}</select></Field>
            <Field label="Data"><input type="date" className={inputCls} value={pDate} onChange={(e) => setPDate(e.target.value)} /></Field>
            <Field label="Importo (€)"><input type="number" min="0.01" step="0.01" required className={inputCls} value={pAmount} onChange={(e) => setPAmount(e.target.value)} /></Field>
            <Field label="Metodo"><input className={inputCls} value={pMethod} onChange={(e) => setPMethod(e.target.value)} /></Field>
            <button className={btnPrimary} disabled={addPay.isPending}>Registra pagamento</button><ErrorLine error={addPay.error} />
          </form>
        </Card>
        <Card title="Nuova fattura">
          <form className="space-y-2" onSubmit={(e) => {
            e.preventDefault()
            const total = Number(iTotal.replace(',', '.'))
            if (!iNumber.trim() || !(total >= 0)) return
            const body: Schemas['InvoiceIn'] = { number: iNumber.trim(), issued_on: iDate, total_eur: total, student_id: iStudent || null }
            addInv.mutate({ body }, { onSuccess: () => { setINumber(''); setITotal('') } })
          }}>
            <Field label="Numero"><input required className={inputCls} value={iNumber} onChange={(e) => setINumber(e.target.value)} /></Field>
            <Field label="Emessa il"><input type="date" className={inputCls} value={iDate} onChange={(e) => setIDate(e.target.value)} /></Field>
            <Field label="Totale (€)"><input type="number" min="0" step="0.01" required className={inputCls} value={iTotal} onChange={(e) => setITotal(e.target.value)} /></Field>
            <Field label="Studente (facoltativo)"><select className={inputCls} value={iStudent} onChange={(e) => setIStudent(e.target.value)}><option value="">nessuno</option>{options.map((o) => <option key={o.id} value={o.id}>{o.label}</option>)}</select></Field>
            <button className={btnPrimary} disabled={addInv.isPending}>Registra fattura</button><ErrorLine error={addInv.error} />
          </form>
        </Card>
      </div>
    </div>
  )
}
EOF

w frontend/src/features/crm/StudentsPage.tsx <<'EOF'
import { useState } from 'react'
import { Tabs } from '../../components/Tabs'
import { LessonsPanel } from './LessonsPanel'
import { MoneyPanel } from './MoneyPanel'
import { RequestsPanel } from './RequestsPanel'
import { StudentsList } from './StudentsList'

const TABS = [['students', 'Studenti'], ['lessons', 'Lezioni'], ['requests', 'Richieste'], ['money', 'Pagamenti e fatture']] as const
type Tab = (typeof TABS)[number][0]

export function StudentsPage() {
  const [tab, setTab] = useState<Tab>('lessons')
  return (
    <div className="space-y-4">
      <h1 className="text-xl font-semibold">Studenti</h1>
      <Tabs tabs={TABS} value={tab} onChange={setTab} />
      {tab === 'students' && <StudentsList />}
      {tab === 'lessons' && <LessonsPanel />}
      {tab === 'requests' && <RequestsPanel />}
      {tab === 'money' && <MoneyPanel />}
    </div>
  )
}
EOF

w frontend/src/features/funnel/FunnelPage.tsx <<'EOF'
import { useGet } from '../../api/queries'
import { rowsOf } from '../../api/records'
import { str } from '../../api/shape'
import { Async } from '../../components/Async'
import { AutoView, isEmptyData } from '../../components/AutoView'
import { Card } from '../../components/Card'
import { EmptyState } from '../../components/EmptyState'
import { RecommendationCard } from '../briefing/RecommendationCard'

export function FunnelPage() {
  const rates = useGet('/api/M03_funnel/rates')
  const stale = useGet('/api/M03_funnel/stale')
  return (
    <div className="space-y-4">
      <h1 className="text-xl font-semibold">Lead e funnel</h1>
      <Card title="Tassi per stadio e fonte">
        <Async q={rates}>
          {(d) => isEmptyData(d)
            ? <EmptyState title="Dati insufficienti">Registra i lead con la fonte e il segmento, e i loro eventi (contatto, prova, iscrizione o perdita): i tassi compaiono con il loro intervallo.</EmptyState>
            : <AutoView value={d} />}
        </Async>
      </Card>
      <Card title="Lead fermi">
        <Async q={stale}>
          {(d) => {
            const rows = rowsOf(d)
            return rows.length === 0
              ? <p className="text-sm">Nessun lead fermo.</p>
              : <div className="space-y-3">{rows.map((r, i) => <RecommendationCard key={str(r['id'], String(i))} rec={r} />)}</div>
          }}
        </Async>
      </Card>
    </div>
  )
}
EOF

w frontend/src/features/demand/DemandPage.tsx <<'EOF'
import { useGet } from '../../api/queries'
import { Async } from '../../components/Async'
import { AutoView, isEmptyData } from '../../components/AutoView'
import { Card } from '../../components/Card'
import { EmptyState } from '../../components/EmptyState'
import { QuantileChart } from '../../components/QuantileChart'
import { detectSeries } from '../../components/series'

export function DemandPage() {
  const q = useGet('/api/M05_demand/forecast')
  return (
    <div className="space-y-4">
      <h1 className="text-xl font-semibold">Domanda e capacità</h1>
      <Async q={q}>
        {(d) => {
          if (isEmptyData(d))
            return <Card><EmptyState title="Previsione non disponibile">Servono lezioni passate e richieste registrate per segmento (anche importate dal calendario): la previsione compare con almeno qualche settimana di storico.</EmptyState></Card>
          const series = detectSeries(d)
          return (
            <>
              {series && <Card title="Previsione per segmento">{series.map((s) => <QuantileChart key={s.name} name={s.name} points={s.points} />)}</Card>}
              <Card title="Dati"><AutoView value={d} /></Card>
            </>
          )
        }}
      </Async>
    </div>
  )
}
EOF

w frontend/src/features/fiscal/FiscalPage.tsx <<'EOF'
import { useGet } from '../../api/queries'
import { isRec } from '../../api/shape'
import { Async } from '../../components/Async'
import { AutoView } from '../../components/AutoView'
import { Card } from '../../components/Card'
import { EmptyState } from '../../components/EmptyState'

const insufficient = (d: unknown): boolean =>
  isRec(d) && (d['status'] === 'insufficient' || (isRec(d['projection']) && d['projection']['status'] === 'insufficient'))

export function FiscalPage() {
  const q = useGet('/api/M09_fiscal/projection')
  return (
    <div className="space-y-4">
      <h1 className="text-xl font-semibold">Fisco</h1>
      <Async q={q}>
        {(d) => (
          <>
            {insufficient(d) && (
              <EmptyState title="Dato mancante">Registra i pagamenti incassati e controlla coefficiente di redditività e aliquote in Impostazioni → Parametri: senza incassi nella finestra la proiezione non si calcola.</EmptyState>
            )}
            <Card title="Incassato, accantonamento, proiezione e soglie"><AutoView value={d} /></Card>
          </>
        )}
      </Async>
      <p className="text-xs opacity-70">Strumento di pianificazione, non consulenza fiscale: verifica soglie e aliquote con il commercialista.</p>
    </div>
  )
}
EOF

w frontend/src/features/journal/JournalPage.tsx <<'EOF'
import { useState } from 'react'
import type { Schemas } from '../../api/client'
import { useGet, useSend } from '../../api/queries'
import { fmtDate, fmtDateTime, numOf, rowsOf } from '../../api/records'
import { str, type Rec } from '../../api/shape'
import { Async } from '../../components/Async'
import { AutoView, isEmptyData } from '../../components/AutoView'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { EmptyState } from '../../components/EmptyState'
import { Field } from '../../components/Field'
import { btnCls, btnPrimary, ErrorLine, inputCls } from '../../components/ui'

type Res = Schemas['brain__modules__m11_journal__schemas__ResolveIn']

export function JournalPage() {
  const decisions = useGet('/api/M11_journal/decisions')
  const calibration = useGet('/api/M11_journal/calibration')
  const create = useSend('POST', '/api/M11_journal/decisions')
  const resolve = useSend('POST', '/api/M11_journal/decisions/{decision_id}/resolve')
  const [question, setQuestion] = useState('')
  const [chosen, setChosen] = useState('')
  const [hypothesis, setHypothesis] = useState('')
  const [pct, setPct] = useState('')
  const [horizon, setHorizon] = useState('')
  const [err, setErr] = useState('')

  function submit(e: React.FormEvent) {
    e.preventDefault()
    const p = pct.trim() === '' ? null : Number(pct.replace(',', '.'))
    if (p !== null && (!Number.isFinite(p) || p < 0 || p > 100)) return setErr('La probabilità è un numero tra 0 e 100.')
    setErr('')
    const body: Schemas['DecisionIn'] = { question: question.trim(), chosen: chosen.trim(), hypothesis: hypothesis.trim() || null, predicted_prob: p === null ? null : p / 100, horizon_on: horizon || null }
    create.mutate({ body }, { onSuccess: () => { setQuestion(''); setChosen(''); setHypothesis(''); setPct(''); setHorizon('') } })
  }
  const answer = (id: string, outcome: boolean) => { const body: Res = { outcome }; resolve.mutate({ params: { decision_id: id }, body }) }

  return (
    <div className="space-y-4">
      <h1 className="text-xl font-semibold">Journal</h1>
      <Card title="Decisioni">
        <Async q={decisions}>
          {(d) => (
            <DataTable<Rec> rows={rowsOf(d)} rowKey={(r) => str(r['id'])}
              empty={<EmptyState title="Nessuna decisione">Annota le decisioni importanti con la probabilità che attribuisci all’esito e la data di verifica: la calibrazione si calcola dagli esiti.</EmptyState>}
              columns={[
                { key: 'd', header: 'Data', cell: (r) => fmtDateTime(r['created_at']) },
                { key: 'q', header: 'Domanda', cell: (r) => str(r['question']) },
                { key: 'c', header: 'Scelta', cell: (r) => str(r['chosen']) },
                { key: 'p', header: 'Probabilità', align: 'right', cell: (r) => (numOf(r['predicted_prob']) === null ? '—' : `${Math.round((numOf(r['predicted_prob']) ?? 0) * 100)}%`) },
                { key: 'h', header: 'Verifica entro', cell: (r) => fmtDate(r['horizon_on']) },
                { key: 'o', header: 'Esito', cell: (r) => {
                  if (typeof r['outcome'] === 'boolean') return r['outcome'] ? 'si è verificata' : 'non si è verificata'
                  const id = str(r['id'])
                  return <div className="flex gap-1"><button className={btnCls} onClick={() => answer(id, true)}>Si è verificata</button><button className={btnCls} onClick={() => answer(id, false)}>No</button></div>
                } },
              ]} />
          )}
        </Async>
        <ErrorLine error={resolve.error} />
      </Card>
      <Card title="Calibrazione e punteggio di Brier">
        <Async q={calibration}>
          {(d) => isEmptyData(d)
            ? <EmptyState title="Dati insufficienti">Servono decisioni con una probabilità prevista e un esito registrato.</EmptyState>
            : <AutoView value={d} />}
        </Async>
      </Card>
      <Card title="Nuova decisione">
        <form onSubmit={submit} className="grid gap-2 sm:grid-cols-2">
          <Field label="Domanda"><input required className={inputCls} value={question} onChange={(e) => setQuestion(e.target.value)} /></Field>
          <Field label="Scelta"><input required className={inputCls} value={chosen} onChange={(e) => setChosen(e.target.value)} /></Field>
          <Field label="Ipotesi (facoltativa)"><input className={inputCls} value={hypothesis} onChange={(e) => setHypothesis(e.target.value)} /></Field>
          <Field label="Probabilità di successo (%)"><input type="number" min="0" max="100" step="1" className={inputCls} value={pct} onChange={(e) => setPct(e.target.value)} /></Field>
          <Field label="Verifica entro"><input type="date" className={inputCls} value={horizon} onChange={(e) => setHorizon(e.target.value)} /></Field>
          <div className="sm:col-span-2">
            {err && <p role="alert" className="text-sm text-red-600 dark:text-red-400">{err}</p>}
            <button className={btnPrimary} disabled={create.isPending}>Registra decisione</button>
            <ErrorLine error={create.error} />
          </div>
        </form>
      </Card>
    </div>
  )
}
EOF

w frontend/src/features/settings/TaxonomiesTab.tsx <<'EOF'
import { useState } from 'react'
import type { Schemas } from '../../api/client'
import { useGet, useSend } from '../../api/queries'
import { parseTaxonomies, type Taxonomy } from '../../api/shape'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { Field } from '../../components/Field'
import { btnCls, btnPrimary, ErrorLine, inputCls } from '../../components/ui'

export function TaxonomiesTab() {
  const q = useGet('/api/M02_crm/taxonomies', { query: { include_archived: true } })
  const add = useSend('POST', '/api/M02_crm/taxonomies')
  const archive = useSend('POST', '/api/M02_crm/taxonomies/{kind}/{code}/archive')
  const restore = useSend('POST', '/api/M02_crm/taxonomies/{kind}/{code}/restore')
  const [kind, setKind] = useState('')
  const [code, setCode] = useState('')
  const [label, setLabel] = useState('')
  const rows = parseTaxonomies(q.data)
  const kinds = [...new Set(rows.map((t) => t.kind))].sort()

  return (
    <div className="space-y-4">
      <Card title="Aggiungi voce">
        <form className="grid gap-2 sm:grid-cols-4" onSubmit={(e) => {
          e.preventDefault()
          if (!kind.trim() || !code.trim() || !label.trim()) return
          const body: Schemas['TaxonomyIn'] = { kind: kind.trim(), code: code.trim(), label: label.trim() }
          add.mutate({ body }, { onSuccess: () => { setCode(''); setLabel('') } })
        }}>
          <Field label="Tipo"><input list="tax-kinds" required className={inputCls} value={kind} onChange={(e) => setKind(e.target.value)} /></Field>
          <datalist id="tax-kinds">{kinds.map((k) => <option key={k} value={k} />)}</datalist>
          <Field label="Codice"><input required className={inputCls} value={code} onChange={(e) => setCode(e.target.value)} /></Field>
          <Field label="Etichetta"><input required className={inputCls} value={label} onChange={(e) => setLabel(e.target.value)} /></Field>
          <div className="flex items-end"><button className={btnPrimary} disabled={add.isPending}>Aggiungi</button></div>
        </form>
        <ErrorLine error={add.error ?? archive.error ?? restore.error ?? q.error} />
      </Card>
      {kinds.map((k) => (
        <Card key={k} title={k}>
          <DataTable<Taxonomy> rows={rows.filter((t) => t.kind === k)} rowKey={(t) => `${t.kind}.${t.code}`}
            columns={[
              { key: 'c', header: 'Codice', cell: (t) => t.code },
              { key: 'l', header: 'Etichetta', cell: (t) => t.label },
              { key: 's', header: 'Stato', cell: (t) => (t.archived ? 'archiviata' : 'attiva') },
              { key: 'a', header: '', cell: (t) => (
                <button className={btnCls} onClick={() => (t.archived ? restore : archive).mutate({ params: { kind: t.kind, code: t.code } })}>{t.archived ? 'Ripristina' : 'Archivia'}</button>
              ) },
            ]} />
        </Card>
      ))}
    </div>
  )
}
EOF

w frontend/src/features/settings/ImportTab.tsx <<'EOF'
import { useState } from 'react'
import type { Schemas } from '../../api/client'
import { useSend } from '../../api/queries'
import { AutoView } from '../../components/AutoView'
import { Card } from '../../components/Card'
import { Field } from '../../components/Field'
import { btnCls, btnPrimary, ErrorLine, inputCls } from '../../components/ui'

const readFile = (f: File): Promise<string> =>
  new Promise((resolve, reject) => {
    const r = new FileReader()
    r.onload = () => resolve(String(r.result ?? ''))
    r.onerror = () => reject(new Error('Lettura del file non riuscita.'))
    r.readAsText(f)
  })

function Source({ label, value, onChange, accept }: { label: string; value: string; onChange: (v: string) => void; accept: string }) {
  const [err, setErr] = useState('')
  return (
    <div className="space-y-1">
      <Field label={label}><textarea rows={6} className={`${inputCls} font-mono`} value={value} onChange={(e) => onChange(e.target.value)} /></Field>
      <input type="file" accept={accept} aria-label={`File per ${label}`} className="text-sm"
        onChange={(e) => { const f = e.target.files?.[0]; if (f) readFile(f).then((t) => { setErr(''); onChange(t) }).catch((x: Error) => setErr(x.message)) }} />
      {err && <p role="alert" className="text-sm text-red-600 dark:text-red-400">{err}</p>}
    </div>
  )
}

function IcsCard() {
  const [content, setContent] = useState('')
  const send = useSend('POST', '/api/M02_crm/import/ics')
  return (
    <Card title="Calendario lezioni (ICS)">
      <div className="space-y-2">
        <Source label="Contenuto ICS (incolla o scegli un file)" value={content} onChange={setContent} accept=".ics,text/calendar" />
        <button className={btnPrimary} disabled={!content.trim() || send.isPending} onClick={() => { const body: Schemas['IcsIn'] = { content }; send.mutate({ body }) }}>Importa</button>
        <ErrorLine error={send.error} />
        {send.data !== undefined && <AutoView value={send.data} />}
      </div>
    </Card>
  )
}

function CsvCard() {
  const [content, setContent] = useState('')
  const [rows, setRows] = useState<Array<[string, string]>>([['paid_on', ''], ['amount_eur', ''], ['student', '']])
  const [delimiter, setDelimiter] = useState('')
  const [dateFormat, setDateFormat] = useState('')
  const send = useSend('POST', '/api/M02_crm/import/payments-csv')
  const run = (dry: boolean) => {
    const mapping = Object.fromEntries(rows.filter(([k, v]) => k.trim() && v.trim()))
    const body: Schemas['CsvIn'] = { content, mapping, delimiter: delimiter || null, date_format: dateFormat || null, dry_run: dry }
    send.mutate({ body })
  }
  return (
    <Card title="Incassi (CSV)">
      <div className="space-y-2">
        <Source label="Contenuto CSV (incolla o scegli un file)" value={content} onChange={setContent} accept=".csv,text/csv" />
        <fieldset className="space-y-1">
          <legend className="text-sm font-medium">Mappatura: campo → nome della colonna nel CSV</legend>
          {rows.map(([k, v], i) => (
            <div key={i} className="flex gap-2">
              <input aria-label="Campo" className={inputCls} value={k} onChange={(e) => setRows(rows.map((r, j): [string, string] => (j === i ? [e.target.value, v] : r)))} />
              <input aria-label={`Colonna per ${k}`} className={inputCls} value={v} onChange={(e) => setRows(rows.map((r, j): [string, string] => (j === i ? [k, e.target.value] : r)))} />
            </div>
          ))}
          <button type="button" className={btnCls} onClick={() => setRows([...rows, ['', '']])}>+ Campo</button>
        </fieldset>
        <div className="grid gap-2 sm:grid-cols-2">
          <Field label="Separatore (facoltativo)"><input maxLength={1} className={inputCls} value={delimiter} onChange={(e) => setDelimiter(e.target.value)} /></Field>
          <Field label="Formato data (facoltativo, es. %d/%m/%Y)"><input className={inputCls} value={dateFormat} onChange={(e) => setDateFormat(e.target.value)} /></Field>
        </div>
        <div className="flex gap-2">
          <button className={btnCls} disabled={!content.trim() || send.isPending} onClick={() => run(true)}>Anteprima (nessuna scrittura)</button>
          <button className={btnPrimary} disabled={!content.trim() || send.isPending} onClick={() => run(false)}>Importa</button>
        </div>
        <ErrorLine error={send.error} />
        {send.data !== undefined && <AutoView value={send.data} />}
      </div>
    </Card>
  )
}

export function ImportTab() {
  return <div className="space-y-4"><IcsCard /><CsvCard /></div>
}
EOF

# --- docs/DECISIONS.md (aggiunta anti-duplicato) ---
mkdir -p docs
[ -f docs/DECISIONS.md ] || printf '# Decisioni\n' > docs/DECISIONS.md
if ! grep -q '^## Passo 5b' docs/DECISIONS.md; then
  printf '\n## Passo 5b (frontend, pagine)\n\n| # | Scelta | Alternative | Motivo |\n|---|--------|-------------|--------|\n' >> docs/DECISIONS.md
fi
d() { if grep -q "^| $1 |" docs/DECISIONS.md; then echo "già presente: $1"; else printf '| %s | %s |\n' "$1" "$2" >> docs/DECISIONS.md; echo "aggiunto: $1"; fi; }
d P5b-1 'Risposte senza modello in OpenAPI (piano M08, tassi M03, previsione M05, proiezione M09, calibrazione M11): `AutoView` generico che riconosce gli Estimate dalla forma `{n, mean|status}`. Colonne esplicite solo dove la forma è nota (M12, richieste e lezioni M02, decisioni M11). | Tipi scritti a mano | Vieta 17.7; da raffinare vedendo i `service.py`.'
d P5b-2 'Grafici: SVG interno `QuantileChart` (banda 80%, linea centrale, capacità tratteggiata); le serie si riconoscono dalla forma (settimana + q10/q50/q90 o Estimate, gruppo per segmento); se non riconosciute resta la tabella. | Libreria di grafici | Vincolo del passo: nessuna nuova libreria.'
d P5b-3 'Briefing con le 5 sezioni di 11.5: «Stato dei modelli» usa `health` del briefing più la calibrazione M11 (facoltativa); «Una domanda» è la prima voce di `missing`. | Endpoint dedicati | Il briefing già le restituisce.'
d P5b-4 'Il feedback invia sempre `note` (null se vuota) e dopo ogni scrittura si invalidano tutte le query. | Aggiornamento mirato | Poche query, codice più semplice.'
d P5b-5 'Chiusura lezione: le chiavi di `outcomes` sono gli `student_id`; l invio resta bloccato finché ogni partecipante ha un esito. | Esito di default «presente» | Evita chiusure involontarie.'
d P5b-6 'Richieste: il motivo (`decline_reason`) è obbligatorio per il rifiuto, non per l accettazione. | Motivo sempre richiesto | Il motivo serve a stimare i rifiuti.'
d P5b-7 'Lezioni: vista settimana lun-dom per giorno locale; `starts_at` inviato in ISO UTC dal campo datetime-local. | Orario senza fuso | Evita spostamenti di giorno.'
d P5b-8 'Import: ICS e CSV letti con FileReader o incollati e inviati nel body JSON; mappatura CSV come righe campo→colonna con anteprima (`dry_run`). | Upload multipart | L API accetta solo JSON.'
d P5b-9 '/oggi precompila il modulo di fine giornata da GET `time-logs` del giorno scelto; i valori restano visibili dopo il salvataggio. | Campi vuoti | Si vede cosa è registrato.'
d P5b-10 'Schede locali nelle pagine con più sezioni (Studenti), senza rotte annidate. | Sotto-rotte | Come P5a-10.'

# FINE SCRIPT