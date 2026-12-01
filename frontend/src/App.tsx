import { Route, Routes } from 'react-router-dom'
import { Layout } from './features/shell/Layout'
import { PlaceholderPage } from './features/placeholders'
import { BriefingPage } from './features/briefing/BriefingPage'
import { TodayPage } from './features/today/TodayPage'
import { StudentsPage } from './features/crm/StudentsPage'
import { FunnelPage } from './features/funnel/FunnelPage'
import { DemandPage } from './features/demand/DemandPage'
import { FiscalPage } from './features/fiscal/FiscalPage'
import { JournalPage } from './features/journal/JournalPage'
import { SettingsPage } from './features/settings/SettingsPage'

export function App() {
  return (
    <Routes>
      <Route element={<Layout />}>
        <Route path="/" element={<BriefingPage />} />
        <Route path="/oggi" element={<TodayPage />} />
        <Route path="/studenti" element={<StudentsPage />} />
        <Route path="/lead" element={<FunnelPage />} />
        <Route path="/domanda" element={<DemandPage />} />
        <Route path="/fisco" element={<FiscalPage />} />
        <Route path="/journal" element={<JournalPage />} />
        <Route path="/impostazioni" element={<SettingsPage />} />
        <Route path="*" element={<PlaceholderPage path="*" />} />
      </Route>
    </Routes>
  )
}
