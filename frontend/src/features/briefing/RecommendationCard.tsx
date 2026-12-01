import { useState } from 'react'
import type { Schemas } from '../../api/client'
import { rowsOf } from '../../api/records'
import { useSend } from '../../api/queries'
import { str, type Rec } from '../../api/shape'
import { isEstimate } from '../../components/AutoView'
import { EstimateBadge } from '../../components/EstimateBadge'
import { btnCls, ErrorLine, inputCls } from '../../components/ui'
import { numOf } from '../../api/records'

type Status = Schemas['FeedbackIn']['status']
const BUTTONS: Array<[Status, string]> = [['accepted', 'Eseguita'], ['ignored', 'Ignorata'], ['disagreed', 'Non d’accordo']]

export function RecommendationCard({ rec, tone = 'action' }: { rec: Rec; tone?: 'action' | 'alert' }) {
  const [why, setWhy] = useState(false)
  const [note, setNote] = useState('')
  const send = useSend('POST', '/api/M12_recommender/recommendations/{rec_id}/feedback')
  const id = str(rec['id'])
  const answer = (status: Status) => {
    const body: Schemas['FeedbackIn'] = { status, note: note.trim() || null }
    send.mutate({ params: { rec_id: id }, body })
  }
  const rationale = rowsOf(rec['rationale'])
  const effort = numOf(rec['effort_hours'])
  const score = numOf(rec['score'])
  const border = tone === 'alert' || rec['blocking'] === true ? 'border-red-400 dark:border-red-600' : 'border-slate-200 dark:border-slate-700'
  return (
    <article className={`space-y-2 rounded-lg border ${border} bg-white p-3 dark:bg-slate-800`}>
      <div className="flex flex-wrap items-center gap-2">
        <h3 className="font-medium">{str(rec['title'])}</h3>
        {rec['blocking'] === true && <span className="rounded bg-red-100 px-1.5 text-xs text-red-800 dark:bg-red-900 dark:text-red-200">bloccante</span>}
      </div>
      <p className="text-sm">{str(rec['action'])}</p>
      <p className="text-xs opacity-70">
        {effort !== null && `Sforzo ≈ ${effort} h · `}Confidenza: {str(rec['confidence'], '—')}
        {score !== null && ` · Punteggio ${score.toLocaleString('it-IT', { maximumFractionDigits: 1 })}`}
      </p>
      {isEstimate(rec['expected_value']) && <p className="text-sm">Valore atteso: <EstimateBadge estimate={rec['expected_value']} /></p>}
      <button type="button" className={btnCls} aria-expanded={why} onClick={() => setWhy(!why)}>Perché?</button>
      {why && (
        <ul className="list-disc space-y-1 pl-5 text-sm">
          {rationale.length === 0 && <li>Nessun dettaglio registrato.</li>}
          {rationale.map((e, i) => (
            <li key={i}>{str(e['label'])}: {str(e['value'])} {isEstimate(e['estimate']) && <EstimateBadge estimate={e['estimate']} />}</li>
          ))}
        </ul>
      )}
      <input aria-label="Nota (facoltativa)" placeholder="Nota (facoltativa)" className={inputCls} value={note} onChange={(e) => setNote(e.target.value)} />
      <div className="flex flex-wrap gap-2">
        {BUTTONS.map(([s, label]) => (
          <button key={s} type="button" className={btnCls} disabled={send.isPending} onClick={() => answer(s)}>{label}</button>
        ))}
      </div>
      <ErrorLine error={send.error} />
    </article>
  )
}
