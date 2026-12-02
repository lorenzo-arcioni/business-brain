import { useState } from 'react'
import type { Schemas } from '../../api/client'
import { useTaxonomies } from '../../api/hooks'
import { useGet, useSend } from '../../api/queries'
import { fmtDate, ymd, rowsOf } from '../../api/records'
import { str, type Rec } from '../../api/shape'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { EmptyState } from '../../components/EmptyState'
import { Field } from '../../components/Field'
import { btnPrimary, ErrorLine, inputCls } from '../../components/ui'

export function VideosPanel() {
  const q = useGet('/api/M02_crm/videos')
  const formats = useTaxonomies('video_format')
  const add = useSend('POST', '/api/M02_crm/videos')
  const [format, setFormat] = useState('')
  const [title, setTitle] = useState('')
  const [day, setDay] = useState(() => ymd(new Date()))
  const [hours, setHours] = useState('')
  const [url, setUrl] = useState('')
  const label = (c: string) => formats.data?.find((f) => f.code === c)?.label ?? c

  return (
    <div className="space-y-4">
      <Card title="Video pubblicati">
        <ErrorLine error={q.error} />
        <DataTable<Rec> rows={rowsOf(q.data)} rowKey={(r) => str(r['id'])}
          empty={<EmptyState title="Nessun video">Registra i video pubblicati: potrai collegare ogni lead al video da cui arriva.</EmptyState>}
          columns={[
            { key: 'd', header: 'Pubblicato', cell: (r) => fmtDate(r['published_on']) },
            { key: 't', header: 'Titolo', cell: (r) => str(r['title']) },
            { key: 'f', header: 'Formato', cell: (r) => label(str(r['format_code'])) },
            { key: 'h', header: 'Ore di produzione', align: 'right', cell: (r) => str(r['production_hours'], '—') },
          ]} />
      </Card>
      <Card title="Nuovo video">
        <form className="grid gap-2 sm:grid-cols-2" onSubmit={(e) => {
          e.preventDefault()
          if (!format || !title.trim()) return
          const h = hours.trim() === '' ? null : Number(hours.replace(',', '.'))
          if (h !== null && (!Number.isFinite(h) || h < 0)) return
          const body: Schemas['VideoIn'] = { format_code: format, title: title.trim(), published_on: day, production_hours: h, url: url.trim() || null }
          add.mutate({ body }, { onSuccess: () => { setTitle(''); setHours(''); setUrl('') } })
        }}>
          <Field label="Formato"><select required className={inputCls} value={format} onChange={(e) => setFormat(e.target.value)}><option value="">scegli…</option>{formats.data?.map((f) => <option key={f.code} value={f.code}>{f.label}</option>)}</select></Field>
          <Field label="Titolo"><input required className={inputCls} value={title} onChange={(e) => setTitle(e.target.value)} /></Field>
          <Field label="Pubblicato il"><input type="date" className={inputCls} value={day} onChange={(e) => setDay(e.target.value)} /></Field>
          <Field label="Ore di produzione (facoltativo)"><input type="number" min="0" step="0.25" className={inputCls} value={hours} onChange={(e) => setHours(e.target.value)} /></Field>
          <div className="sm:col-span-2"><Field label="Link (facoltativo)"><input className={inputCls} value={url} onChange={(e) => setUrl(e.target.value)} /></Field></div>
          <div className="sm:col-span-2"><button className={btnPrimary} disabled={add.isPending}>Registra video</button><ErrorLine error={add.error} /></div>
        </form>
      </Card>
    </div>
  )
}
