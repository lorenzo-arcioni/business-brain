import { useState } from 'react'
import type { Schemas } from '../../api/client'
import { useGet, useSend } from '../../api/queries'
import { eur, fmtDate, rowsOf, ymd } from '../../api/records'
import { str, type Rec } from '../../api/shape'
import { Card } from '../../components/Card'
import { DataTable } from '../../components/DataTable'
import { EmptyState } from '../../components/EmptyState'
import { Field } from '../../components/Field'
import { btnPrimary, ErrorLine, inputCls } from '../../components/ui'
import { useStudents } from './useCrm'

export function MoneyPanel() {
  const { options, names } = useStudents()
  const payments = useGet('/api/M02_crm/payments')
  const invoices = useGet('/api/M02_crm/invoices')
  const addPay = useSend('POST', '/api/M02_crm/payments')
  const addInv = useSend('POST', '/api/M02_crm/invoices')
  const [pStudent, setPStudent] = useState('')
  const [pDate, setPDate] = useState(() => ymd(new Date()))
  const [pAmount, setPAmount] = useState('')
  const [pMethod, setPMethod] = useState('')
  const [iNumber, setINumber] = useState('')
  const [iDate, setIDate] = useState(() => ymd(new Date()))
  const [iTotal, setITotal] = useState('')
  const [iStudent, setIStudent] = useState('')
  const who = (r: Rec) => names.get(str(r['student_id'])) ?? '—'

  return (
    <div className="space-y-4">
      <div className="grid gap-4 lg:grid-cols-2">
        <Card title="Pagamenti incassati">
          <ErrorLine error={payments.error} />
          <DataTable<Rec> rows={rowsOf(payments.data)} rowKey={(r, i) => str(r['id'], String(i))}
            empty={<EmptyState title="Nessun pagamento">Registra ogni incasso (data, importo, studente): è la base del tracker fiscale a criterio di cassa.</EmptyState>}
            columns={[
              { key: 'd', header: 'Data', cell: (r) => fmtDate(r['paid_on']) },
              { key: 's', header: 'Studente', cell: who },
              { key: 'a', header: 'Importo', align: 'right', cell: (r) => eur(r['amount_eur']) },
              { key: 'm', header: 'Metodo', cell: (r) => str(r['method'], '—') },
            ]} />
        </Card>
        <Card title="Fatture">
          <ErrorLine error={invoices.error} />
          <DataTable<Rec> rows={rowsOf(invoices.data)} rowKey={(r, i) => str(r['id'], String(i))}
            empty={<EmptyState title="Nessuna fattura">Registra le fatture emesse con numero, data e totale.</EmptyState>}
            columns={[
              { key: 'n', header: 'Numero', cell: (r) => str(r['number']) },
              { key: 'd', header: 'Emessa il', cell: (r) => fmtDate(r['issued_on']) },
              { key: 's', header: 'Studente', cell: who },
              { key: 't', header: 'Totale', align: 'right', cell: (r) => eur(r['total_eur']) },
            ]} />
        </Card>
      </div>
      <div className="grid gap-4 lg:grid-cols-2">
        <Card title="Nuovo pagamento">
          <form className="space-y-2" onSubmit={(e) => {
            e.preventDefault()
            const amount = Number(pAmount.replace(',', '.'))
            if (!pStudent || !(amount > 0)) return
            const body: Schemas['PaymentIn'] = { student_id: pStudent, paid_on: pDate, amount_eur: amount, method: pMethod.trim() || null }
            addPay.mutate({ body }, { onSuccess: () => { setPAmount(''); setPMethod('') } })
          }}>
            <Field label="Studente"><select required className={inputCls} value={pStudent} onChange={(e) => setPStudent(e.target.value)}><option value="">scegli…</option>{options.map((o) => <option key={o.id} value={o.id}>{o.label}</option>)}</select></Field>
            <Field label="Data"><input type="date" className={inputCls} value={pDate} onChange={(e) => setPDate(e.target.value)} /></Field>
            <Field label="Importo (€)"><input type="number" min="0.01" step="0.01" required className={inputCls} value={pAmount} onChange={(e) => setPAmount(e.target.value)} /></Field>
            <Field label="Metodo"><input className={inputCls} value={pMethod} onChange={(e) => setPMethod(e.target.value)} /></Field>
            <button className={btnPrimary} disabled={addPay.isPending}>Registra pagamento</button><ErrorLine error={addPay.error} />
          </form>
        </Card>
        <Card title="Nuova fattura">
          <form className="space-y-2" onSubmit={(e) => {
            e.preventDefault()
            const total = Number(iTotal.replace(',', '.'))
            if (!iNumber.trim() || !(total >= 0)) return
            const body: Schemas['InvoiceIn'] = { number: iNumber.trim(), issued_on: iDate, total_eur: total, student_id: iStudent || null }
            addInv.mutate({ body }, { onSuccess: () => { setINumber(''); setITotal('') } })
          }}>
            <Field label="Numero"><input required className={inputCls} value={iNumber} onChange={(e) => setINumber(e.target.value)} /></Field>
            <Field label="Emessa il"><input type="date" className={inputCls} value={iDate} onChange={(e) => setIDate(e.target.value)} /></Field>
            <Field label="Totale (€)"><input type="number" min="0" step="0.01" required className={inputCls} value={iTotal} onChange={(e) => setITotal(e.target.value)} /></Field>
            <Field label="Studente (facoltativo)"><select className={inputCls} value={iStudent} onChange={(e) => setIStudent(e.target.value)}><option value="">nessuno</option>{options.map((o) => <option key={o.id} value={o.id}>{o.label}</option>)}</select></Field>
            <button className={btnPrimary} disabled={addInv.isPending}>Registra fattura</button><ErrorLine error={addInv.error} />
          </form>
        </Card>
      </div>
    </div>
  )
}
