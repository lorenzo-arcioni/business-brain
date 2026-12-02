import { HelpPanel } from '../help/HelpPanel'
import { useState } from 'react'
import { Card } from '../../components/Card'
import { EmptyState } from '../../components/EmptyState'
import { HistoryTab } from './HistoryTab'
import { ModulesTab } from './ModulesTab'
import { ParamsTab } from './ParamsTab'
import { ImportTab } from './ImportTab'
import { TaxonomiesTab } from './TaxonomiesTab'

const TABS = [
  ['params', 'Parametri'],
  ['modules', 'Moduli'],
  ['history', 'Storico'],
  ['taxonomies', 'Tassonomie'],
  ['import', 'Import'],
] as const
type Tab = (typeof TABS)[number][0]

export function SettingsPage() {
  const [tab, setTab] = useState<Tab>('params')
  return (
    <div className="space-y-4">
      <h1 className="text-xl font-semibold">Impostazioni</h1>
      <HelpPanel id="impostazioni" />
      <div role="tablist" className="flex gap-1 overflow-x-auto">
        {TABS.map(([id, label]) => (
          <button key={id} role="tab" aria-selected={tab === id} onClick={() => setTab(id)}
            className={`whitespace-nowrap rounded-md px-3 py-1 text-sm ${tab === id ? 'bg-indigo-600 text-white' : 'hover:bg-slate-200 dark:hover:bg-slate-700'}`}>
            {label}
          </button>
        ))}
      </div>
      {tab === 'params' && <ParamsTab />}
      {tab === 'modules' && <ModulesTab />}
      {tab === 'history' && <HistoryTab />}
      {tab === 'taxonomies' && <TaxonomiesTab />}
      {tab === 'import' && <ImportTab />}
    </div>
  )
}
