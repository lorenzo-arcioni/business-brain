import { useState } from 'react'
import type { Schemas } from '../../api/client'
import { useTaxonomies } from '../../api/hooks'
import { useSend } from '../../api/queries'
import { fmtDate } from '../../api/records'
import { str } from '../../api/shape'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { EmptyState } from '../../components/EmptyState'
import { Field } from '../../components/Field'
import { btnPrimary, ErrorLine, inputCls } from '../../components/ui'
import { usePeople, useStudents } from './useCrm'

export function StudentsList() {
  const { rows, names, query } = useStudents()
  const people = usePeople()
  const segments = useTaxonomies('segment')
  const addPerson = useSend('POST', '/api/M02_crm/people')
  const addStudent = useSend('POST', '/api/M02_crm/students')
  const [name, setName] = useState('')
  const [minor, setMinor] = useState(false)
  const [consent, setConsent] = useState(false)
  const [person, setPerson] = useState('')
  const [segment, setSegment] = useState('')
  const [level, setLevel] = useState('')

  return (
    <div className="space-y-4">
      <Card title="Studenti">
        <ErrorLine error={query.error} />
        <DataTable rows={rows} rowKey={(r) => str(r['id'])}
          empty={<EmptyState title="Nessuno studente">Registra una persona e poi uno studente con il suo segmento; le lezioni e i pagamenti si collegano agli studenti.</EmptyState>}
          columns={[
            { key: 'n', header: 'Studente', cell: (r) => names.get(str(r['id'])) ?? str(r['id']).slice(0, 8) },
            { key: 's', header: 'Segmento', cell: (r) => str(r['segment_code'], '—') },
            { key: 'l', header: 'Livello', cell: (r) => str(r['level'], '—') },
            { key: 'a', header: 'Attivo', cell: (r) => (r['active'] === false ? 'no' : 'sì') },
            { key: 'f', header: 'Prima lezione', cell: (r) => fmtDate(r['first_lesson_on']) },
          ]} />
      </Card>
      <div className="grid gap-4 md:grid-cols-2">
        <Card title="Nuova persona">
          <form className="space-y-2" onSubmit={(e) => {
            e.preventDefault()
            const body: Schemas['PersonIn'] = { name: name.trim() || null, is_minor: minor, guardian_consent: consent }
            addPerson.mutate({ body }, { onSuccess: () => { setName(''); setMinor(false); setConsent(false) } })
          }}>
            <Field label="Nome (resta cifrato)"><input className={inputCls} value={name} onChange={(e) => setName(e.target.value)} /></Field>
            <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={minor} onChange={(e) => setMinor(e.target.checked)} />Minorenne</label>
            {minor && <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={consent} onChange={(e) => setConsent(e.target.checked)} />Consenso del genitore o tutore</label>}
            <button className={btnPrimary} disabled={addPerson.isPending}>Aggiungi persona</button>
            <ErrorLine error={addPerson.error} />
          </form>
        </Card>
        <Card title="Nuovo studente">
          <form className="space-y-2" onSubmit={(e) => {
            e.preventDefault()
            if (!person || !segment) return
            const body: Schemas['StudentIn'] = { person_id: person, segment_code: segment, level: level.trim() || null }
            addStudent.mutate({ body }, { onSuccess: () => { setPerson(''); setLevel('') } })
          }}>
            <Field label="Persona"><select required className={inputCls} value={person} onChange={(e) => setPerson(e.target.value)}><option value="">scegli…</option>{people.map((p) => <option key={p.id} value={p.id}>{p.label}</option>)}</select></Field>
            <Field label="Segmento"><select required className={inputCls} value={segment} onChange={(e) => setSegment(e.target.value)}><option value="">scegli…</option>{segments.data?.map((s) => <option key={s.code} value={s.code}>{s.label}</option>)}</select></Field>
            <Field label="Livello"><input className={inputCls} value={level} onChange={(e) => setLevel(e.target.value)} /></Field>
            <button className={btnPrimary} disabled={addStudent.isPending}>Aggiungi studente</button>
            <ErrorLine error={addStudent.error} />
          </form>
        </Card>
      </div>
    </div>
  )
}
