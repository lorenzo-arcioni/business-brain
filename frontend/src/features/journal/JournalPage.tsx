import { HelpPanel } from '../help/HelpPanel'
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
      <HelpPanel id="journal" />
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
                  if (r['recommendation_id']) return '—'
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
