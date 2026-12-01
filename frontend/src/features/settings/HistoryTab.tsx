import { useState } from 'react'
import { useHistory, useRollback } from '../../api/hooks'
import type { HistoryRow } from '../../api/shape'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { EmptyState } from '../../components/EmptyState'
import { btnCls, ErrorLine, inputCls } from '../../components/ui'

const show = (v: unknown): string => {
  const s = JSON.stringify(v) ?? ''
  return s.length > 60 ? `${s.slice(0, 57)}…` : s
}

export function HistoryTab() {
  const { data, isLoading, error } = useHistory()
  const rollback = useRollback()
  const [key, setKey] = useState('')
  const [reason, setReason] = useState('')
  const [msg, setMsg] = useState('')
  const [localError, setLocalError] = useState('')
  const rows = (data ?? []).filter((r) => !key || r.key === key)
  const keys = [...new Set((data ?? []).map((r) => r.key))].sort()

  function restore(k: string, toVersion: number | null, label: string) {
    setMsg('')
    if (!reason.trim()) return setLocalError('Indica il motivo del ripristino.')
    setLocalError('')
    if (!window.confirm(`Ripristinare ${k} a ${label}?`)) return
    rollback.mutate({ key: k, toVersion, reason: reason.trim() }, { onSuccess: () => setMsg(`${k} ripristinato a ${label}.`) })
  }

  if (isLoading) return <p>Caricamento…</p>
  return (
    <Card title="Storico della configurazione">
      <div className="mb-3 grid gap-2 sm:grid-cols-2">
        <label className="text-sm">Parametro
          <select className={inputCls} value={key} onChange={(e) => setKey(e.target.value)}>
            <option value="">tutti</option>
            {keys.map((k) => <option key={k} value={k}>{k}</option>)}
          </select>
        </label>
        <label className="text-sm">Motivo del ripristino
          <input className={inputCls} value={reason} onChange={(e) => setReason(e.target.value)} />
        </label>
      </div>
      {key && <button className={`${btnCls} mb-3`} disabled={rollback.isPending} onClick={() => restore(key, null, 'valore di fabbrica')}>Ripristina il valore di fabbrica</button>}
      <ErrorLine error={error ?? rollback.error ?? (localError ? new Error(localError) : null)} />
      {msg && <p role="status" className="mb-2 text-sm">{msg}</p>}
      <DataTable<HistoryRow>
        rows={rows}
        rowKey={(r, i) => `${r.key}-${r.version ?? i}-${i}`}
        empty={<EmptyState title="Nessuna modifica registrata">Le modifiche ai parametri, con il loro motivo, compariranno qui.</EmptyState>}
        columns={[
          { key: 'at', header: 'Quando', cell: (r) => (r.at ? new Date(r.at).toLocaleString('it-IT') : '—') },
          { key: 'key', header: 'Parametro', cell: (r) => r.key },
          { key: 'ver', header: 'Versione', cell: (r) => r.version ?? '—' },
          { key: 'val', header: 'Nuovo valore', cell: (r) => <code className="text-xs">{show(r.value)}</code> },
          { key: 'old', header: 'Prima', cell: (r) => <code className="text-xs">{show(r.old)}</code> },
          { key: 'why', header: 'Motivo', cell: (r) => r.reason || '—' },
          { key: 'act', header: '', cell: (r) => r.version !== null && (
            <button className={btnCls} disabled={rollback.isPending} onClick={() => restore(r.key, r.version, `il valore della modifica ${r.version}`)}>Ripristina questo valore</button>
          ) },
        ]}
      />
    </Card>
  )
}
