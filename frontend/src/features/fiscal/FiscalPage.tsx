import { HelpPanel } from '../help/HelpPanel'
import { useGet } from '../../api/queries'
import { eur, numOf, rowsOf } from '../../api/records'
import { isRec, str, strList, type Rec } from '../../api/shape'
import { Async } from '../../components/Async'
import { isEstimate } from '../../components/AutoView'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { EmptyState } from '../../components/EmptyState'
import { EstimateBadge } from '../../components/EstimateBadge'

const pct = (v: unknown): string => {
  const n = numOf(v)
  return n === null ? '—' : `${(n * 100).toLocaleString('it-IT', { maximumFractionDigits: 1 })}%`
}
const ALERTS: Record<string, string> = {
  level: 'Soglia di permanenza: livello raggiunto',
  exit_reached: 'Soglia di uscita raggiunta',
  q90_over: 'Lo scenario alto (90°) supera la soglia di permanenza',
}

export function FiscalPage() {
  const q = useGet('/api/M09_fiscal/projection')
  return (
    <div className="space-y-4">
      <h1 className="text-xl font-semibold">Fisco</h1>
      <HelpPanel id="fisco" />
      <Async q={q}>
        {(d) => {
          const f: Rec = isRec(d) ? d : {}
          const proj: Rec = isRec(f['projected_eur']) ? f['projected_eur'] : {}
          const th: Rec = isRec(f['thresholds']) ? f['thresholds'] : {}
          const missing = strList(f['missing_params'])
          const alerts = rowsOf(th['alerts'])
          const levels: Rec[] = [['stay', 'Permanenza'], ['exit', 'Uscita']].map(([k, label]) => ({ label, ...(isRec(th[k]) ? th[k] : {}) }))
          return (
            <>
              {missing.length > 0 && <EmptyState title="Parametri mancanti">Imposta in Impostazioni → Parametri: {missing.join(', ')}. Senza di essi l’accantonamento non si calcola.</EmptyState>}
              {proj['status'] === 'insufficient' && <EmptyState title="Proiezione non disponibile">Registra i pagamenti incassati: senza incassi nelle ultime settimane la proiezione a fine anno non si calcola.</EmptyState>}
              {alerts.length > 0 && (
                <Card title="Allarmi">
                  <ul className="space-y-1 text-sm">
                    {alerts.map((a, i) => <li key={i} role="alert" className={a['blocking'] === true ? 'text-red-600 dark:text-red-400' : ''}>{ALERTS[str(a['code'])] ?? str(a['code'])}{a['level'] != null && ` (${pct(a['level'])})`}</li>)}
                  </ul>
                </Card>
              )}
              <Card title={`Anno ${str(f['year'])} (incassi per cassa)`}>
                <dl className="grid grid-cols-[max-content_1fr] gap-x-4 gap-y-1 text-sm">
                  <dt className="opacity-70">Incassato finora</dt><dd>{eur(f['collected_eur'])}</dd>
                  <dt className="opacity-70">Accantonamento</dt><dd>{f['reserve_eur'] == null ? '—' : eur(f['reserve_eur'])}</dd>
                  <dt className="opacity-70">Proiezione a fine anno</dt>
                  <dd>{isEstimate(proj['estimate']) && proj['status'] === 'ok' ? <><EstimateBadge estimate={proj['estimate']} /> <span className="text-xs opacity-70">({eur(proj['q10'])} – {eur(proj['q90'])})</span></> : '—'}</dd>
                </dl>
              </Card>
              <Card title="Soglie">
                <DataTable<Rec> rows={levels} rowKey={(r) => str(r['label'])}
                  columns={[
                    { key: 'l', header: 'Soglia', cell: (r) => str(r['label']) },
                    { key: 'e', header: 'Importo', align: 'right', cell: (r) => eur(r['eur']) },
                    { key: 'p', header: 'Incassato', align: 'right', cell: (r) => pct(r['pct_collected']) },
                    { key: 'x', header: 'Prob. di superarla', align: 'right', cell: (r) => pct(r['p_exceed']) },
                  ]} />
              </Card>
            </>
          )
        }}
      </Async>
      <p className="text-xs opacity-70">Strumento di pianificazione, non consulenza fiscale: verifica soglie e aliquote con il commercialista.</p>
    </div>
  )
}
