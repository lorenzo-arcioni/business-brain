// Briefing (11.5): 1 Oggi, 2 Le 3 azioni, 3 Allarmi, 4 Stato dei modelli, 5 Una domanda.
import { HelpPanel } from '../help/HelpPanel'
import { Link } from 'react-router-dom'
import { useTaxonomies } from '../../api/hooks'
import { useGet } from '../../api/queries'
import { fmtDate, fmtDateTime, numOf, rowsOf } from '../../api/records'
import { isRec, str, type Rec } from '../../api/shape'
import { Async } from '../../components/Async'
import { AutoView, isEmptyData } from '../../components/AutoView'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { EmptyState } from '../../components/EmptyState'
import { RecommendationCard } from './RecommendationCard'

function TodayCard({ today }: { today: Rec | null }) {
  const cats = useTaxonomies('time_category')
  const label = (c: string) => cats.data?.find((t) => t.code === c)?.label ?? c
  if (!today)
    return (
      <EmptyState title="Nessun piano per oggi" action={<Link className="text-indigo-600 underline dark:text-indigo-400" to="/impostazioni">Vai ai moduli</Link>}>
        Registra le ore dei giorni scorsi con «+ Ore» e le lezioni in calendario, poi ricalcola il modulo Capacità in Impostazioni → Moduli.
      </EmptyState>
    )
  const hours = isRec(today['hours']) ? Object.entries(today['hours']) : []
  return (
    <div className="space-y-2">
      <p>Ore consigliate: <strong>{numOf(today['total_h'])?.toLocaleString('it-IT') ?? '—'} h</strong> <span className="text-xs opacity-70">(piano del {fmtDate(today['plan_on'])})</span></p>
      <DataTable<[string, unknown]> rows={hours} rowKey={([c]) => c}
        columns={[{ key: 'c', header: 'Categoria', cell: ([c]) => label(c) }, { key: 'h', header: 'Ore', align: 'right', cell: ([, h]) => numOf(h)?.toLocaleString('it-IT') ?? '—' }]} />
    </div>
  )
}

export function BriefingPage() {
  const q = useGet('/api/M12_recommender/briefing')
  const cal = useGet('/api/M11_journal/calibration')
  return (
    <div className="space-y-4">
      <h1 className="text-xl font-semibold">Briefing</h1>
      <HelpPanel id="briefing" />
      <Async q={q}>
        {(raw) => {
          const b: Rec = isRec(raw) ? raw : {}
          const actions = rowsOf(b['actions'])
          const alerts = rowsOf(b['alerts'])
          const missing = rowsOf(b['missing'])
          const health = rowsOf(b['health'])
          return (
            <>
              <p className="text-xs opacity-70">Generato il {fmtDateTime(b['generated_at'])}</p>
              <Card title="Oggi"><TodayCard today={isRec(b['today']) ? b['today'] : null} /></Card>
              <Card title="Le azioni di oggi">
                {actions.length === 0 ? (
                  <EmptyState title="Nessuna azione proposta">Registra lead, lezioni, pagamenti e ore: il briefing propone le azioni quando ci sono dati sufficienti.</EmptyState>
                ) : (
                  <div className="space-y-3">{actions.map((r) => <RecommendationCard key={str(r['id'])} rec={r} />)}</div>
                )}
              </Card>
              {alerts.length > 0 && (
                <Card title="Allarmi"><div className="space-y-3">{alerts.map((r) => <RecommendationCard key={str(r['id'])} rec={r} tone="alert" />)}</div></Card>
              )}
              <Card title="Stato dei modelli">
                <DataTable<Rec> rows={health} rowKey={(r) => str(r['module_id'])}
                  empty={<p className="text-sm">Nessun modulo registrato.</p>}
                  columns={[
                    { key: 'm', header: 'Modulo', cell: (r) => str(r['module_id']) },
                    { key: 's', header: 'Stato', cell: (r) => (r['enabled'] === false ? `spento${r['disabled_reason'] ? ` (${str(r['disabled_reason'])})` : ''}` : 'acceso') },
                    { key: 'h', header: 'Salute', cell: (r) => str(r['health']) },
                    { key: 'l', header: 'Ultimo run', cell: (r) => fmtDateTime(r['last_run_at']) },
                  ]} />
                {!cal.error && !isEmptyData(cal.data) && (
                  <details className="mt-3"><summary className="cursor-pointer text-sm">Calibrazione recente</summary><div className="mt-2"><AutoView value={cal.data} /></div></details>
                )}
              </Card>
              <Card title="Una domanda">
                {missing[0] ? <RecommendationCard rec={missing[0]} /> : <p className="text-sm">Nessun dato mancante da registrare.</p>}
              </Card>
            </>
          )
        }}
      </Async>
    </div>
  )
}
