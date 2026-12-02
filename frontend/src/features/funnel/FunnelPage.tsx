import { HelpPanel } from '../help/HelpPanel'
import { useState } from 'react'
import { useGet } from '../../api/queries'
import { rowsOf } from '../../api/records'
import { isRec, str, type Rec } from '../../api/shape'
import { Async } from '../../components/Async'
import { isEmptyData, isEstimate } from '../../components/AutoView'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { EmptyState } from '../../components/EmptyState'
import { EstimateBadge } from '../../components/EstimateBadge'
import { Tabs } from '../../components/Tabs'
import { LeadsPanel } from './LeadsPanel'
import { VideosPanel } from './VideosPanel'

const STAGES: Record<string, string> = { lead_to_trial: 'Lead → prova', trial_to_paying: 'Prova → pagante' }
const TABS = [['rates', 'Tassi'], ['leads', 'Lead'], ['videos', 'Video']] as const
type Tab = (typeof TABS)[number][0]
const rowsIn = (d: unknown): Rec[] => rowsOf(isRec(d) && 'rows' in d ? d['rows'] : d)

function Rates() {
  const rates = useGet('/api/M03_funnel/rates')
  const stale = useGet('/api/M03_funnel/stale')
  return (
    <div className="space-y-4">
      <Card title="Tassi per stadio e fonte">
        <p className="mb-2 text-xs opacity-70">Il numero grande è la stima; tra parentesi quadre l’intervallo all’80%. Più prove ci sono, più l’intervallo si stringe. Sotto la soglia minima di prove non si mostra nessun tasso.</p>
        <Async q={rates}>
          {(d) => isEmptyData(d)
            ? <EmptyState title="Dati insufficienti">Registra i lead con fonte e segmento e i loro eventi, poi ricalcola il modulo Funnel in Impostazioni → Moduli.</EmptyState>
            : <DataTable<Rec> rows={rowsIn(d)} rowKey={(r) => `${str(r['source_code'])}.${str(r['segment_code'])}.${str(r['stage'])}`}
                columns={[
                  { key: 'f', header: 'Fonte', cell: (r) => str(r['source_code']) },
                  { key: 's', header: 'Segmento', cell: (r) => str(r['segment_code']) },
                  { key: 'g', header: 'Stadio', cell: (r) => STAGES[str(r['stage'])] ?? str(r['stage']) },
                  { key: 'n', header: 'Successi / prove', align: 'right', cell: (r) => `${str(r['successes'])} / ${str(r['trials'])}` },
                  { key: 'e', header: 'Stima', cell: (r) => (isEstimate(r['estimate']) ? <EstimateBadge estimate={r['estimate']} digits={2} /> : '—') },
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

export function FunnelPage() {
  const [tab, setTab] = useState<Tab>('rates')
  return (
    <div className="space-y-4">
      <h1 className="text-xl font-semibold">Lead e funnel</h1>
      <HelpPanel id="lead" />
      <Tabs tabs={TABS} value={tab} onChange={setTab} />
      {tab === 'rates' && <Rates />}
      {tab === 'leads' && <LeadsPanel />}
      {tab === 'videos' && <VideosPanel />}
    </div>
  )
}
