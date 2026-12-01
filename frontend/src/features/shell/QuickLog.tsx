// Inserimento rapido ore (M08): una cifra per categoria + energia. Upsert giorno+categoria lato backend.
import { useState } from 'react'
import { useMutation, useQueryClient } from '@tanstack/react-query'
import { call, type Schemas } from '../../api/client'
import { useTaxonomies } from '../../api/hooks'
import { btnCls, btnPrimary, inputCls } from '../../components/ui'

const today = () => new Date(Date.now() - new Date().getTimezoneOffset() * 60000).toISOString().slice(0, 10)

export function QuickLog() {
  const qc = useQueryClient()
  const cats = useTaxonomies('time_category')
  const [open, setOpen] = useState(false)
  const [day, setDay] = useState(today())
  const [hours, setHours] = useState<Record<string, string>>({})
  const [energy, setEnergy] = useState('')
  const [note, setNote] = useState('')
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null)

  const save = useMutation({
    mutationFn: (body: Schemas['QuickIn']) => call('POST', '/api/M08_capacity/time-logs/quick', { body }),
    onSuccess: () => {
      setMsg({ ok: true, text: 'Ore salvate.' })
      setHours({})
      void qc.invalidateQueries()
    },
    onError: (e: Error) => setMsg({ ok: false, text: e.message }),
  })

  function submit(ev: React.FormEvent) {
    ev.preventDefault()
    const entries = Object.entries(hours).filter(([, v]) => v.trim() !== '')
    const parsed = entries.map(([k, v]) => [k, Number(v.replace(',', '.'))] as const)
    if (parsed.length === 0) return setMsg({ ok: false, text: 'Inserisci almeno una cifra.' })
    if (parsed.some(([, n]) => !Number.isFinite(n) || n < 0)) return setMsg({ ok: false, text: 'Le ore devono essere numeri non negativi.' })
    // QuickIn non ha un campo categoria: `hours` è la mappa categoria → ore (verificare con schema.d.ts).
    const body: Schemas['QuickIn'] = { log_on: day, hours: Object.fromEntries(parsed), energy: energy ? Number(energy) : null, note: note || null }
    setMsg(null)
    save.mutate(body)
  }

  return (
    <div className="relative">
      <button type="button" className={btnPrimary} aria-expanded={open} onClick={() => setOpen(!open)}>+ Ore</button>
      {open && (
        <form onSubmit={submit} className="absolute right-0 top-full mt-2 w-[min(92vw,24rem)] space-y-2 rounded-lg border border-slate-200 bg-white p-3 shadow-lg dark:border-slate-700 dark:bg-slate-800" aria-label="Inserimento rapido ore">
          <label className="block text-sm">Giorno<input type="date" className={inputCls} value={day} onChange={(e) => setDay(e.target.value)} /></label>
          {cats.isLoading && <p className="text-sm">Caricamento categorie…</p>}
          {cats.isError && <p role="alert" className="text-sm text-red-600 dark:text-red-400">{cats.error.message}</p>}
          {cats.data?.length === 0 && <p className="text-sm">Nessuna categoria di tempo: controlla le tassonomie.</p>}
          <div className="grid max-h-64 grid-cols-2 gap-2 overflow-y-auto">
            {cats.data?.map((c) => (
              <label key={c.code} className="text-xs">{c.label}
                <input type="number" step="0.25" min="0" className={inputCls} value={hours[c.code] ?? ''}
                  onChange={(e) => setHours({ ...hours, [c.code]: e.target.value })} />
              </label>
            ))}
          </div>
          <label className="block text-sm">Energia (1-5)
            <select className={inputCls} value={energy} onChange={(e) => setEnergy(e.target.value)}>
              <option value="">non indicata</option>
              {[1, 2, 3, 4, 5].map((n) => <option key={n} value={n}>{n}</option>)}
            </select>
          </label>
          <label className="block text-sm">Nota<input className={inputCls} value={note} onChange={(e) => setNote(e.target.value)} /></label>
          {msg && <p role={msg.ok ? 'status' : 'alert'} className={`text-sm ${msg.ok ? '' : 'text-red-600 dark:text-red-400'}`}>{msg.text}</p>}
          <div className="flex gap-2">
            <button type="submit" className={btnPrimary} disabled={save.isPending}>Salva</button>
            <button type="button" className={btnCls} onClick={() => setOpen(false)}>Chiudi</button>
          </div>
        </form>
      )}
    </div>
  )
}
