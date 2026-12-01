import { NavLink, Outlet } from 'react-router-dom'
import { useModules } from '../../api/hooks'
import { QuickLog } from './QuickLog'

const link = ({ isActive }: { isActive: boolean }) =>
  `whitespace-nowrap rounded-md px-2 py-1 text-sm ${isActive ? 'bg-indigo-600 text-white' : 'hover:bg-slate-200 dark:hover:bg-slate-700'}`

export function Layout() {
  const { data, error } = useModules()
  const items = (data ?? [])
    .flatMap((m) => (m.enabled && m.ui ? [{ ...m.ui, id: m.id }] : []))
    .sort((a, b) => a.order - b.order)
  return (
    <div className="min-h-screen bg-slate-50 text-slate-900 dark:bg-slate-900 dark:text-slate-100">
      <header className="sticky top-0 z-20 border-b border-slate-200 bg-white/90 backdrop-blur dark:border-slate-700 dark:bg-slate-900/90">
        <div className="mx-auto flex max-w-6xl items-center gap-3 px-3 py-2">
          <span className="font-semibold">Business Brain</span>
          <nav aria-label="Menu principale" className="flex flex-1 gap-1 overflow-x-auto">
            {items.map((i) => (
              <NavLink key={i.id} to={i.route} end={i.route === '/'} className={link}>{i.label}</NavLink>
            ))}
            <NavLink to="/impostazioni" className={link}>Impostazioni</NavLink>
          </nav>
          {error && <span className="text-xs text-red-600 dark:text-red-400" title={error.message}>menu non disponibile</span>}
          <QuickLog />
        </div>
      </header>
      <main className="mx-auto max-w-6xl space-y-4 p-3 sm:p-6">
        <Outlet />
      </main>
    </div>
  )
}
