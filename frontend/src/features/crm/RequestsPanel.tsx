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
