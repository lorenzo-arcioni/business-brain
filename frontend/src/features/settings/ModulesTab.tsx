import { useState } from 'react'
import { call } from '../../api/client'
import { useModules, useRunModule, useToggleModule } from '../../api/hooks'
import type { ModuleInfo } from '../../api/shape'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { btnCls, ErrorLine } from '../../components/ui'

const healthCls: Record<string, string> = {
  ok: 'bg-green-100 text-green-800 dark:bg-green-900 dark:text-green-200',
  degradato: 'bg-amber-100 text-amber-800 dark:bg-amber-900 dark:text-amber-200',
  errore: 'bg-red-100 text-red-800 dark:bg-red-900 dark:text-red-200',
}

export function ModulesTab() {
  const { data, isLoading, error } = useModules()
  const run = useRunModule()
  const toggle = useToggleModule()
  const [msg, setMsg] = useState('')
  const busy = (id: string) => (run.isPending && run.variables === id) || (toggle.isPending && toggle.variables?.id === id)

  function onRun(m: ModuleInfo) {
    setMsg('')
    run.mutate(m.id, { onSuccess: () => setMsg(`Ricalcolo di ${m.name} completato.`) })
  }
  async function onToggle(m: ModuleInfo) {
    setMsg('')
    if (m.enabled) {
      try {
        const p = await call<{ impact?: string[] }>('POST', '/api/modules/{module_id}/disable', { params: { module_id: m.id }, query: { dry_run: true } })
        const impact = p.impact ?? []
        const text = impact.length > 0 ? `Spegnere ${m.name}? Si spegneranno anche: ${impact.join(', ')}.` : `Spegnere ${m.name}?`
        if (!window.confirm(text)) return
      } catch (e) {
        return setMsg(e instanceof Error ? e.message : 'Anteprima non riuscita.')
      }
    }
    toggle.mutate({ id: m.id, enable: !m.enabled }, { onSuccess: () => setMsg(`${m.name}: ${m.enabled ? 'spento' : 'acceso'}.`) })
  }

  if (isLoading) return <p>Caricamento…</p>
  return (
    <Card title="Moduli">
      <ErrorLine error={error ?? run.error ?? toggle.error} />
      {msg && <p role="status" className="mb-2 text-sm">{msg}</p>}
      <DataTable
        rows={data ?? []}
        rowKey={(m) => m.id}
        columns={[
          { key: 'name', header: 'Modulo', cell: (m) => <><strong>{m.name}</strong><div className="text-xs opacity-70">{m.id}</div></> },
          { key: 'state', header: 'Stato', cell: (m) => (m.enabled ? 'acceso' : `spento${m.reason ? ` (${m.reason})` : ''}`) },
          { key: 'health', header: 'Salute', cell: (m) => <span className={`rounded px-1.5 py-0.5 text-xs ${healthCls[m.health] ?? 'bg-slate-100 dark:bg-slate-700'}`}>{m.health}</span> },
          { key: 'deps', header: 'Dipendenze', cell: (m) => (
            <span className="text-xs">{m.dependsOn.join(', ') || '—'}{m.optionalDeps.length > 0 && <span className="opacity-70"> · opz.: {m.optionalDeps.join(', ')}</span>}</span>
          ) },
          { key: 'last', header: 'Ultimo run', cell: (m) => (m.lastRunAt ? new Date(m.lastRunAt).toLocaleString('it-IT') : 'mai') },
          { key: 'act', header: '', cell: (m) => (
            <div className="flex gap-1">
              <button className={btnCls} disabled={!m.enabled || busy(m.id)} onClick={() => onRun(m)}>Ricalcola</button>
              <button className={btnCls} disabled={busy(m.id)} onClick={() => onToggle(m)}>{m.enabled ? 'Spegni' : 'Accendi'}</button>
            </div>
          ) },
        ]}
      />
    </Card>
  )
}
