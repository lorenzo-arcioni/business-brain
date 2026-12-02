import { HelpPanel } from '../help/HelpPanel'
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
      <HelpPanel id="domanda" />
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
