// Modulo di fine giornata: una cifra per categoria + energia 1-5. Precompila da ciò che è già registrato.
import { useEffect, useState } from 'react'
import type { Schemas } from '../../api/client'
import { useTaxonomies } from '../../api/hooks'
import { useGet, useSend } from '../../api/queries'
import { fmtDate, numOf, rowsOf, ymd } from '../../api/records'
import { isRec, str } from '../../api/shape'
import { Card } from '../../components/Card'
import { btnPrimary, ErrorLine, inputCls } from '../../components/ui'

export function DayLogForm() {
  const [day, setDay] = useState(() => ymd(new Date()))
  const cats = useTaxonomies('time_category')
  const logs = useGet('/api/M08_capacity/time-logs', { query: { from: day, to: day } })
  const save = useSend('POST', '/api/M08_capacity/time-logs/quick')
  const [hours, setHours] = useState<Record<string, string>>({})
  const [energy, setEnergy] = useState('')
  const [note, setNote] = useState('')
  const [msg, setMsg] = useState('')

  useEffect(() => {
    const h: Record<string, string> = {}
    let e = ''
    for (const r of rowsOf(logs.data)) {
      if (isRec(r['hours'])) {
        for (const [c, v] of Object.entries(r['hours'])) {
          const n = numOf(v)
          if (n !== null) h[c] = String(n)
        }
      } else {
        const c = str(r['category'] ?? r['category_code'])
        const n = numOf(r['hours'])
        if (c && n !== null) h[c] = String(n)
      }

      if (r['energy'] != null) e = String(r['energy'])
    }
    setHours(h)
    setEnergy(e)
  }, [logs.dataUpdatedAt, day])

  function submit(ev: React.FormEvent) {
    ev.preventDefault()
    const entries = Object.entries(hours).filter(([, v]) => v.trim() !== '').map(([k, v]) => [k, Number(v.replace(',', '.'))] as const)
    if (entries.length === 0) return setMsg('Inserisci almeno una cifra.')
    if (entries.some(([, n]) => !Number.isFinite(n) || n < 0)) return setMsg('Le ore devono essere numeri non negativi.')
    const body: Schemas['QuickIn'] = { log_on: day, hours: Object.fromEntries(entries), energy: energy ? Number(energy) : null, note: note || null }
    setMsg('')
    save.mutate({ body }, {
      onSuccess: () => {
        const tot = Object.values(body.hours).reduce((s, n) => s + n, 0)
        setMsg(`Registrato: ${tot.toLocaleString('it-IT')} h il ${fmtDate(day)}.`)
      },
    })
  }

  return (
    <Card title="Fine giornata">
      <form onSubmit={submit} className="space-y-3">
        <label className="block text-sm">Giorno<input type="date" className={inputCls} value={day} onChange={(e) => setDay(e.target.value)} /></label>
        {cats.data?.length === 0 && <p className="text-sm">Nessuna categoria di tempo: controlla le tassonomie in Impostazioni.</p>}
        <div className="grid grid-cols-2 gap-2 sm:grid-cols-3">
          {cats.data?.map((c) => (
            <label key={c.code} className="text-xs">{c.label}
              <input type="number" step="0.25" min="0" className={inputCls} value={hours[c.code] ?? ''} onChange={(e) => setHours({ ...hours, [c.code]: e.target.value })} />
            </label>
          ))}
        </div>
        <div className="grid gap-2 sm:grid-cols-2">
          <label className="text-sm">Energia (1-5)
            <select className={inputCls} value={energy} onChange={(e) => setEnergy(e.target.value)}>
              <option value="">non indicata</option>
              {[1, 2, 3, 4, 5].map((n) => <option key={n} value={n}>{n}</option>)}
            </select>
          </label>
          <label className="text-sm">Nota<input className={inputCls} value={note} onChange={(e) => setNote(e.target.value)} /></label>
        </div>
        <div className="flex items-center gap-3">
          <button type="submit" className={btnPrimary} disabled={save.isPending}>Salva</button>
          {msg && <span role="status" className="text-sm">{msg}</span>}
        </div>
        <ErrorLine error={save.error} />
      </form>
    </Card>
  )
}
