import { useState } from 'react'
import type { Schemas } from '../../api/client'
import { useSend } from '../../api/queries'
import { AutoView } from '../../components/AutoView'
import { Card } from '../../components/Card'
import { Field } from '../../components/Field'
import { btnCls, btnPrimary, ErrorLine, inputCls } from '../../components/ui'

const readFile = (f: File): Promise<string> =>
  new Promise((resolve, reject) => {
    const r = new FileReader()
    r.onload = () => resolve(String(r.result ?? ''))
    r.onerror = () => reject(new Error('Lettura del file non riuscita.'))
    r.readAsText(f)
  })

function Source({ label, value, onChange, accept }: { label: string; value: string; onChange: (v: string) => void; accept: string }) {
  const [err, setErr] = useState('')
  return (
    <div className="space-y-1">
      <Field label={label}><textarea rows={6} className={`${inputCls} font-mono`} value={value} onChange={(e) => onChange(e.target.value)} /></Field>
      <input type="file" accept={accept} aria-label={`File per ${label}`} className="text-sm"
        onChange={(e) => { const f = e.target.files?.[0]; if (f) readFile(f).then((t) => { setErr(''); onChange(t) }).catch((x: Error) => setErr(x.message)) }} />
      {err && <p role="alert" className="text-sm text-red-600 dark:text-red-400">{err}</p>}
    </div>
  )
}

function IcsCard() {
  const [content, setContent] = useState('')
  const send = useSend('POST', '/api/M02_crm/import/ics')
  return (
    <Card title="Calendario lezioni (ICS)">
      <div className="space-y-2">
        <Source label="Contenuto ICS (incolla o scegli un file)" value={content} onChange={setContent} accept=".ics,text/calendar" />
        <button className={btnPrimary} disabled={!content.trim() || send.isPending} onClick={() => { const body: Schemas['IcsIn'] = { content }; send.mutate({ body }) }}>Importa</button>
        <ErrorLine error={send.error} />
        {send.data !== undefined && <AutoView value={send.data} />}
      </div>
    </Card>
  )
}

function CsvCard() {
  const [content, setContent] = useState('')
  const [rows, setRows] = useState<Array<[string, string]>>([['paid_on', ''], ['amount_eur', ''], ['student', '']])
  const [delimiter, setDelimiter] = useState('')
  const [dateFormat, setDateFormat] = useState('')
  const send = useSend('POST', '/api/M02_crm/import/payments-csv')
  const run = (dry: boolean) => {
    const mapping = Object.fromEntries(rows.filter(([k, v]) => k.trim() && v.trim()))
    const body: Schemas['CsvIn'] = { content, mapping, delimiter: delimiter || null, date_format: dateFormat || null, dry_run: dry }
    send.mutate({ body })
  }
  return (
    <Card title="Incassi (CSV)">
      <div className="space-y-2">
        <Source label="Contenuto CSV (incolla o scegli un file)" value={content} onChange={setContent} accept=".csv,text/csv" />
        <fieldset className="space-y-1">
          <legend className="text-sm font-medium">Mappatura: campo → nome della colonna nel CSV</legend>
          {rows.map(([k, v], i) => (
            <div key={i} className="flex gap-2">
              <input aria-label="Campo" className={inputCls} value={k} onChange={(e) => setRows(rows.map((r, j): [string, string] => (j === i ? [e.target.value, v] : r)))} />
              <input aria-label={`Colonna per ${k}`} className={inputCls} value={v} onChange={(e) => setRows(rows.map((r, j): [string, string] => (j === i ? [k, e.target.value] : r)))} />
            </div>
          ))}
          <button type="button" className={btnCls} onClick={() => setRows([...rows, ['', '']])}>+ Campo</button>
        </fieldset>
        <div className="grid gap-2 sm:grid-cols-2">
          <Field label="Separatore (facoltativo)"><input maxLength={1} className={inputCls} value={delimiter} onChange={(e) => setDelimiter(e.target.value)} /></Field>
          <Field label="Formato data (facoltativo, es. %d/%m/%Y)"><input className={inputCls} value={dateFormat} onChange={(e) => setDateFormat(e.target.value)} /></Field>
        </div>
        <div className="flex gap-2">
          <button className={btnCls} disabled={!content.trim() || send.isPending} onClick={() => run(true)}>Anteprima (nessuna scrittura)</button>
          <button className={btnPrimary} disabled={!content.trim() || send.isPending} onClick={() => run(false)}>Importa</button>
        </div>
        <ErrorLine error={send.error} />
        {send.data !== undefined && <AutoView value={send.data} />}
      </div>
    </Card>
  )
}

export function ImportTab() {
  return <div className="space-y-4"><IcsCard /><CsvCard /></div>
}
