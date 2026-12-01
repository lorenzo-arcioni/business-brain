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
