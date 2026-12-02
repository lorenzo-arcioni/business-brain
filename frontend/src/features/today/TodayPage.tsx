import { HelpPanel } from '../help/HelpPanel'
import { useGet } from '../../api/queries'
import { isRec, strList } from '../../api/shape'
import { Async } from '../../components/Async'
import { AutoView, isEmptyData } from '../../components/AutoView'
import { Card } from '../../components/Card'
import { EmptyState } from '../../components/EmptyState'
import { DayLogForm } from './DayLogForm'

const PLAN_ALERTS: Record<string, string> = {
  overload: 'Sovraccarico: le ore fisse superano il massimo del giorno.',
  rest_day_lessons: 'Ci sono lezioni in un giorno di riposo.',
  wellbeing: 'Carico alto da più settimane: i contenuti di oggi sono sospesi.',
}

export function TodayPage() {
  const plan = useGet('/api/M08_capacity/plan')
  return (
    <div className="space-y-4">
      <h1 className="text-xl font-semibold">Oggi</h1>
      <HelpPanel id="oggi" />
      <Card title="Piano del giorno">
        <Async q={plan}>
          {(d) => {
            if (isEmptyData(d))
              return <EmptyState title="Piano non disponibile">Registra le ore con «+ Ore» e le lezioni in calendario: il piano compare quando il modulo Capacità ha dati.</EmptyState>
            const alerts = isRec(d) ? strList(d['alerts']) : []
            return (
              <div className="space-y-3">
                {alerts.map((a) => <p key={a} role="alert" className="text-sm text-red-600 dark:text-red-400">{PLAN_ALERTS[a] ?? a}</p>)}
                <AutoView value={d} />
              </div>
            )
          }}
        </Async>
      </Card>
      <DayLogForm />
    </div>
  )
}
