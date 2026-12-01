#!/usr/bin/env bash
# Passo 5b (3/3): correzioni di compatibilità con i service.py. Sovrascrive 3 pagine.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p frontend/src/features/funnel frontend/src/features/demand frontend/src/features/fiscal

cat > frontend/src/features/funnel/FunnelPage.tsx <<'EOF'
import { useGet } from '../../api/queries'
import { rowsOf } from '../../api/records'
import { isRec, str, type Rec } from '../../api/shape'
import { Async } from '../../components/Async'
import { isEmptyData, isEstimate } from '../../components/AutoView'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { EmptyState } from '../../components/EmptyState'
import { EstimateBadge } from '../../components/EstimateBadge'

const STAGES: Record<string, string> = { lead_to_trial: 'Lead → prova', trial_to_paying: 'Prova → pagante' }
const rowsIn = (d: unknown): Rec[] => rowsOf(isRec(d) && 'rows' in d ? d['rows'] : d)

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
            : <DataTable<Rec> rows={rowsIn(d)} rowKey={(r) => `${str(r['source_code'])}.${str(r['segment_code'])}.${str(r['stage'])}`}
                columns={[
                  { key: 'f', header: 'Fonte', cell: (r) => str(r['source_code']) },
                  { key: 's', header: 'Segmento', cell: (r) => str(r['segment_code']) },
                  { key: 'g', header: 'Stadio', cell: (r) => STAGES[str(r['stage'])] ?? str(r['stage']) },
                  { key: 'n', header: 'Successi / prove', align: 'right', cell: (r) => `${str(r['successes'])} / ${str(r['trials'])}` },
                  { key: 'e', header: 'Stima', cell: (r) => (isEstimate(r['estimate']) ? <EstimateBadge estimate={r['estimate']} /> : '—') },
                ]} />}
        </Async>
      </Card>
      <Card title="Lead fermi">
        <Async q={stale}>
          {(d) => (
            <DataTable<Rec> rows={rowsIn(d)} rowKey={(r, i) => str(r['lead_id'], String(i))}
              empty={<p className="text-sm">Nessun lead fermo.</p>}
              columns={[
                { key: 'p', header: 'Lead', cell: (r) => str(r['pseudonym']) },
                { key: 'f', header: 'Fonte', cell: (r) => str(r['source_code']) },
                { key: 's', header: 'Segmento', cell: (r) => str(r['segment_code']) },
                { key: 'd', header: 'Giorni senza contatto', align: 'right', cell: (r) => str(r['days']) },
              ]} />
          )}
        </Async>
      </Card>
    </div>
  )
}
EOF

cat > frontend/src/features/demand/DemandPage.tsx <<'EOF'
import { useGet } from '../../api/queries'
import { isRec } from '../../api/shape'
import { Async } from '../../components/Async'
import { AutoView, isEmptyData } from '../../components/AutoView'
import { Card } from '../../components/Card'
import { EmptyState } from '../../components/EmptyState'
import { QuantileChart } from '../../components/QuantileChart'
import { detectSeries } from '../../components/series'

export function DemandPage() {
  const q = useGet('/api/M05_demand/forecast')
  const plan = useGet('/api/M08_capacity/plan')
  const week = isRec(plan.data) && isRec(plan.data['week']) ? plan.data['week'] : null
  return (
    <div className="space-y-4">
      <h1 className="text-xl font-semibold">Domanda e capacità</h1>
      {week && (
        <Card title="Questa settimana: capacità e domanda">
          <AutoView value={{ capacity_hours: week['capacity_hours'], demand: week['demand'], pressure: week['pressure'] }} />
        </Card>
      )}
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

cat > frontend/src/features/fiscal/FiscalPage.tsx <<'EOF'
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
EOF
echo "ok"