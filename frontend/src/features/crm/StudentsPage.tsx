import { HelpPanel } from '../help/HelpPanel'
import { useState } from 'react'
import { Tabs } from '../../components/Tabs'
import { LessonsPanel } from './LessonsPanel'
import { MoneyPanel } from './MoneyPanel'
import { RequestsPanel } from './RequestsPanel'
import { StudentsList } from './StudentsList'

const TABS = [['students', 'Studenti'], ['lessons', 'Lezioni'], ['requests', 'Richieste'], ['money', 'Pagamenti e fatture']] as const
type Tab = (typeof TABS)[number][0]

export function StudentsPage() {
  const [tab, setTab] = useState<Tab>('lessons')
  return (
    <div className="space-y-4">
      <h1 className="text-xl font-semibold">Studenti</h1>
      <HelpPanel id="studenti" />
      <Tabs tabs={TABS} value={tab} onChange={setTab} />
      {tab === 'students' && <StudentsList />}
      {tab === 'lessons' && <LessonsPanel />}
      {tab === 'requests' && <RequestsPanel />}
      {tab === 'money' && <MoneyPanel />}
    </div>
  )
}
