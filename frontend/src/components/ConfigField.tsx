import type { FieldDef } from '../api/configSchema'
import type { Draft } from './configCodec'
import { btnCls, inputCls } from './ui'

const DAYS = ['Lun', 'Mar', 'Mer', 'Gio', 'Ven', 'Sab', 'Dom']
const dayLabel = (k: string): string => {
  const n = Number(k)
  return k.trim() !== '' && Number.isInteger(n) && n >= 0 && n <= 6 ? (DAYS[n] ?? k) : k
}

interface Props {
  def: FieldDef
  draft: Draft
  onChange: (d: Draft) => void
  error?: string
}

function Scalar({ def, id, draft, onChange }: Omit<Props, 'error'> & { id: string }) {
  if (def.kind === 'bool')
    return <input id={id} type="checkbox" checked={draft === true} onChange={(e) => onChange(e.target.checked)} />
  const v = String(draft)
  if (def.options)
    return (
      <select id={id} className={inputCls} value={v} onChange={(e) => onChange(e.target.value)}>
        {def.nullable && <option value="">non impostato</option>}
        {def.options.map((o) => <option key={o} value={o}>{o}</option>)}
      </select>
    )
  if (def.kind === 'int' || def.kind === 'float')
    return (
      <input id={id} type="number" inputMode="decimal" step={def.kind === 'int' ? 1 : 'any'} className={inputCls}
        placeholder={def.nullable ? 'non impostato' : undefined} value={v} onChange={(e) => onChange(e.target.value)} />
    )
  return <input id={id} type={def.sensitive ? 'password' : 'text'} className={inputCls} value={v} onChange={(e) => onChange(e.target.value)} />
}

function Weekdays({ def, draft, onChange }: Omit<Props, 'error'>) {
  const vals = draft as string[]
  return (
    <div className="grid grid-cols-7 gap-1">
      {vals.map((v, i) => (
        <label key={i} className="flex flex-col text-xs">
          {DAYS[i]}
          <input type="number" step="any" className={inputCls} value={v}
            onChange={(e) => onChange(vals.map((x, j) => (j === i ? e.target.value : x)))} />
        </label>
      ))}
      <span className="sr-only">{def.label}</span>
    </div>
  )
}

function MapRows({ def, draft, onChange }: Omit<Props, 'error'>) {
  const rows = draft as Array<[string, string]>
  const fixed = def.widget === 'weekdays'
  const numeric = def.itemKind === 'int' || def.itemKind === 'float'
  const set = (i: number, k: string, v: string) => onChange(rows.map((r, j): [string, string] => (j === i ? [k, v] : r)))
  return (
    <div className="space-y-1">
      {rows.map(([k, v], i) => (
        <div key={i} className="flex items-center gap-2">
          {fixed ? <span className="w-12 text-xs">{dayLabel(k)}</span> : (
            <input aria-label="Chiave" className={inputCls} value={k} onChange={(e) => set(i, e.target.value, v)} />
          )}
          <input aria-label={`Valore ${k}`} type={numeric ? 'number' : 'text'} step="any" className={inputCls} value={v}
            onChange={(e) => set(i, k, e.target.value)} />
          {!fixed && <button type="button" className={btnCls} aria-label={`Rimuovi ${k}`} onClick={() => onChange(rows.filter((_, j) => j !== i))}>✕</button>}
        </div>
      ))}
      {!fixed && <button type="button" className={btnCls} onClick={() => onChange([...rows, ['', '']])}>+ Aggiungi voce</button>}
    </div>
  )
}

export function ConfigField({ def, draft, onChange, error }: Props) {
  const id = `cfg-${def.key}`
  const title = def.unit ? `${def.label} (${def.unit})` : def.label
  const badge = def.dangerous && <span className="ml-2 rounded bg-amber-100 px-1 text-xs text-amber-800 dark:bg-amber-900 dark:text-amber-200">sensibile</span>
  const grouped = def.kind === 'map' || (def.kind === 'list' && def.widget === 'weekdays')
  return (
    <div className="space-y-1">
      {def.kind === 'bool' ? (
        <label className="flex items-center gap-2 text-sm font-medium">
          <Scalar def={def} id={id} draft={draft} onChange={onChange} />
          {title}{badge}
        </label>
      ) : grouped ? (
        <fieldset className="space-y-1">
          <legend className="text-sm font-medium">{title}{badge}</legend>
          {def.kind === 'map' ? <MapRows def={def} draft={draft} onChange={onChange} /> : <Weekdays def={def} draft={draft} onChange={onChange} />}
        </fieldset>
      ) : (
        <>
          <label htmlFor={id} className="block text-sm font-medium">{title}{badge}</label>
          {def.kind === 'list' ? (
            <input id={id} className={inputCls} placeholder="valori separati da virgola" value={String(draft)} onChange={(e) => onChange(e.target.value)} />
          ) : (
            <Scalar def={def} id={id} draft={draft} onChange={onChange} />
          )}
        </>
      )}
      {def.nullable && draft === '' && <p className="text-xs text-slate-500 dark:text-slate-400">non impostato</p>}
      {def.help && <p className="text-xs text-slate-500 dark:text-slate-400">{def.help}</p>}
      {error && <p role="alert" className="text-sm text-red-600 dark:text-red-400">{error}</p>}
    </div>
  )
}
