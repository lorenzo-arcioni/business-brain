import { useState } from 'react'
import type { Schemas } from '../../api/client'
import { useTaxonomies } from '../../api/hooks'
import { useGet, useSend } from '../../api/queries'
import { fmtDate, rowsOf } from '../../api/records'
import { isRec, str, type Rec } from '../../api/shape'
import { btnCls, btnPrimary, ErrorLine, inputCls } from '../../components/ui'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { EmptyState } from '../../components/EmptyState'
import { Field } from '../../components/Field'

const STATUS: Record<string, string> = { nuovo: 'Nuovo', contattato: 'Contattato', prova: 'In prova', pagante: 'Pagante', perso: 'Perso' }
const daysSince = (r: Rec): string => {
  const t = new Date(str(r['last_contact_at'] ?? r['created_at'])).getTime()
  return Number.isNaN(t) ? '—' : String(Math.floor((Date.now() - t) / 86_400_000))
}

function Actions({ lead }: { lead: Rec }) {
  const id = str(lead['id'])
  const status = str(lead['status'])
  const reasons = useTaxonomies('lost_reason')
  const send = useSend('POST', '/api/M02_crm/leads/{lead_id}/events')
  const [mode, setMode] = useState<'' | 'convert' | 'lose'>('')
  const [level, setLevel] = useState('')
  const [reason, setReason] = useState('')
  const [err, setErr] = useState('')
  const fire = (body: Schemas['LeadEventIn']) => send.mutate({ params: { lead_id: id }, body }, { onSuccess: () => { setMode(''); setErr('') } })
  if (status === 'pagante' || status === 'perso') return <span className="text-xs opacity-60">chiuso</span>
  return (
    <div className="space-y-1">
      <div className="flex flex-wrap gap-1">
        <button className={btnCls} disabled={send.isPending} onClick={() => fire({ kind: 'contact' })}>Contattato</button>
        {status !== 'prova' && <button className={btnCls} disabled={send.isPending} onClick={() => fire({ kind: 'trial' })}>Prova</button>}
        <button className={btnCls} onClick={() => setMode(mode === 'convert' ? '' : 'convert')}>Iscritto…</button>
        <button className={btnCls} onClick={() => setMode(mode === 'lose' ? '' : 'lose')}>Perso…</button>
      </div>
      {mode === 'convert' && (
        <div className="flex gap-1">
          <input aria-label="Livello (facoltativo)" placeholder="Livello (facoltativo)" className={inputCls} value={level} onChange={(e) => setLevel(e.target.value)} />
          <button className={btnPrimary} disabled={send.isPending} onClick={() => fire({ kind: 'convert', level: level.trim() || null })}>Conferma</button>
        </div>
      )}
      {mode === 'lose' && (
        <div className="flex gap-1">
          <select aria-label="Motivo della perdita" className={inputCls} value={reason} onChange={(e) => setReason(e.target.value)}>
            <option value="">motivo…</option>{reasons.data?.map((t) => <option key={t.code} value={t.code}>{t.label}</option>)}
          </select>
          <button className={btnPrimary} disabled={send.isPending} onClick={() => (reason ? fire({ kind: 'lose', reason_code: reason }) : setErr('Il motivo è obbligatorio.'))}>Conferma</button>
        </div>
      )}
      {err && <p role="alert" className="text-xs text-red-600 dark:text-red-400">{err}</p>}
      <ErrorLine error={send.error} />
    </div>
  )
}

function NewLead() {
  const sources = useTaxonomies('lead_source')
  const segments = useTaxonomies('segment')
  const videos = useGet('/api/M02_crm/videos')
  const addPerson = useSend('POST', '/api/M02_crm/people')
  const addLead = useSend('POST', '/api/M02_crm/leads')
  const [name, setName] = useState('')
  const [source, setSource] = useState('')
  const [segment, setSegment] = useState('')
  const [video, setVideo] = useState('')
  const [note, setNote] = useState('')

  async function submit(e: React.FormEvent) {
    e.preventDefault()
    if (!source || !segment) return
    try {
      const person = await addPerson.mutateAsync({ body: { name: name.trim() || null, is_minor: false, guardian_consent: false } satisfies Schemas['PersonIn'] })
      if (!isRec(person)) return
      const body: Schemas['LeadIn'] = { person_id: str(person['id']), source_code: source, segment_code: segment, video_id: video || null, note: note.trim() || null }
      await addLead.mutateAsync({ body })
      setName(''); setNote(''); setVideo('')
    } catch { /* l'errore compare sotto */ }
  }

  return (
    <Card title="Nuovo lead">
      <form onSubmit={submit} className="grid gap-2 sm:grid-cols-2">
        <Field label="Nome (resta cifrato)"><input className={inputCls} value={name} onChange={(e) => setName(e.target.value)} /></Field>
        <Field label="Fonte"><select required className={inputCls} value={source} onChange={(e) => setSource(e.target.value)}><option value="">scegli…</option>{sources.data?.map((s) => <option key={s.code} value={s.code}>{s.label}</option>)}</select></Field>
        <Field label="Segmento"><select required className={inputCls} value={segment} onChange={(e) => setSegment(e.target.value)}><option value="">scegli…</option>{segments.data?.map((s) => <option key={s.code} value={s.code}>{s.label}</option>)}</select></Field>
        <Field label="Video di provenienza (facoltativo)"><select className={inputCls} value={video} onChange={(e) => setVideo(e.target.value)}><option value="">nessuno</option>{rowsOf(videos.data).map((v) => <option key={str(v['id'])} value={str(v['id'])}>{str(v['title'])}</option>)}</select></Field>
        <div className="sm:col-span-2"><Field label="Nota (facoltativa)"><input className={inputCls} value={note} onChange={(e) => setNote(e.target.value)} /></Field></div>
        <div className="sm:col-span-2">
          <button className={btnPrimary} disabled={addPerson.isPending || addLead.isPending}>Aggiungi lead</button>
          <ErrorLine error={addPerson.error ?? addLead.error} />
        </div>
      </form>
    </Card>
  )
}

export function LeadsPanel() {
  const [openOnly, setOpenOnly] = useState(true)
  const q = useGet('/api/M02_crm/leads', { query: { open_only: openOnly } })
  return (
    <div className="space-y-4">
      <NewLead />
      <Card title="Lead" actions={<label className="flex items-center gap-1 text-sm"><input type="checkbox" checked={openOnly} onChange={(e) => setOpenOnly(e.target.checked)} />Solo aperti</label>}>
        <ErrorLine error={q.error} />
        <DataTable<Rec> rows={rowsOf(q.data)} rowKey={(r) => str(r['id'])}
          empty={<EmptyState title="Nessun lead">Aggiungi il primo lead con la sua fonte: da qui registri contatto, prova, iscrizione o perdita.</EmptyState>}
          columns={[
            { key: 'p', header: 'Lead', cell: (r) => str(r['pseudonym']) },
            { key: 'f', header: 'Fonte', cell: (r) => str(r['source_code']) },
            { key: 's', header: 'Segmento', cell: (r) => str(r['segment_code']) },
            { key: 'st', header: 'Stato', cell: (r) => STATUS[str(r['status'])] ?? str(r['status']) },
            { key: 'c', header: 'Creato', cell: (r) => fmtDate(r['created_at']) },
            { key: 'd', header: 'Giorni dall’ultimo contatto', align: 'right', cell: (r) => daysSince(r) },
            { key: 'a', header: 'Azioni', cell: (r) => <Actions lead={r} /> },
          ]} />
      </Card>
    </div>
  )
}
