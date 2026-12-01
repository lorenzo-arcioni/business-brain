import { useState } from 'react'
import type { Schemas } from '../../api/client'
import { useGet, useSend } from '../../api/queries'
import { parseTaxonomies, type Taxonomy } from '../../api/shape'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { Field } from '../../components/Field'
import { btnCls, btnPrimary, ErrorLine, inputCls } from '../../components/ui'

export function TaxonomiesTab() {
  const q = useGet('/api/M02_crm/taxonomies', { query: { include_archived: true } })
  const add = useSend('POST', '/api/M02_crm/taxonomies')
  const archive = useSend('POST', '/api/M02_crm/taxonomies/{kind}/{code}/archive')
  const restore = useSend('POST', '/api/M02_crm/taxonomies/{kind}/{code}/restore')
  const [kind, setKind] = useState('')
  const [code, setCode] = useState('')
  const [label, setLabel] = useState('')
  const rows = parseTaxonomies(q.data)
  const kinds = [...new Set(rows.map((t) => t.kind))].sort()

  return (
    <div className="space-y-4">
      <Card title="Aggiungi voce">
        <form className="grid gap-2 sm:grid-cols-4" onSubmit={(e) => {
          e.preventDefault()
          if (!kind.trim() || !code.trim() || !label.trim()) return
          const body: Schemas['TaxonomyIn'] = { kind: kind.trim(), code: code.trim(), label: label.trim(), sort: 0 }
          add.mutate({ body }, { onSuccess: () => { setCode(''); setLabel('') } })
        }}>
          <Field label="Tipo"><input list="tax-kinds" required className={inputCls} value={kind} onChange={(e) => setKind(e.target.value)} /></Field>
          <datalist id="tax-kinds">{kinds.map((k) => <option key={k} value={k} />)}</datalist>
          <Field label="Codice"><input required className={inputCls} value={code} onChange={(e) => setCode(e.target.value)} /></Field>
          <Field label="Etichetta"><input required className={inputCls} value={label} onChange={(e) => setLabel(e.target.value)} /></Field>
          <div className="flex items-end"><button className={btnPrimary} disabled={add.isPending}>Aggiungi</button></div>
        </form>
        <ErrorLine error={add.error ?? archive.error ?? restore.error ?? q.error} />
      </Card>
      {kinds.map((k) => (
        <Card key={k} title={k}>
          <DataTable<Taxonomy> rows={rows.filter((t) => t.kind === k)} rowKey={(t) => `${t.kind}.${t.code}`}
            columns={[
              { key: 'c', header: 'Codice', cell: (t) => t.code },
              { key: 'l', header: 'Etichetta', cell: (t) => t.label },
              { key: 's', header: 'Stato', cell: (t) => (t.archived ? 'archiviata' : 'attiva') },
              { key: 'a', header: '', cell: (t) => (
                <button className={btnCls} onClick={() => (t.archived ? restore : archive).mutate({ params: { kind: t.kind, code: t.code } })}>{t.archived ? 'Ripristina' : 'Archivia'}</button>
              ) },
            ]} />
        </Card>
      ))}
    </div>
  )
}
