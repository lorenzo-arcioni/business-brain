import { useGet } from '../../api/queries'
import { labelOf, rowsOf } from '../../api/records'
import { str } from '../../api/shape'

export interface Opt { id: string; label: string }

export function usePeople(): Opt[] {
  const q = useGet('/api/M02_crm/people')
  return rowsOf(q.data).map((p) => ({ id: str(p['id']), label: labelOf(p) }))
}

export function useStudents() {
  const students = useGet('/api/M02_crm/students')
  const people = new Map(usePeople().map((p) => [p.id, p.label]))
  const options: Opt[] = rowsOf(students.data).map((s) => ({ id: str(s['id']), label: people.get(str(s['person_id'])) ?? labelOf(s) }))
  return { options, names: new Map(options.map((o) => [o.id, o.label])), rows: rowsOf(students.data), query: students }
}
