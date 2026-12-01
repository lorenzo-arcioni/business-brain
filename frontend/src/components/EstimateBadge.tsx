// Forma di `Estimate` (17.5.4). Se status = insufficient mostra solo n.
export interface EstimateLike {
  mean?: number | null
  lo80?: number | null
  hi80?: number | null
  n: number
  status?: string
}

const fmt = (x: number, digits: number) => x.toLocaleString('it-IT', { maximumFractionDigits: digits })

export function EstimateBadge({ estimate, unit = '', digits = 1 }: { estimate: EstimateLike; unit?: string; digits?: number }) {
  const { mean, lo80, hi80, n, status } = estimate
  if (status === 'insufficient' || mean == null) {
    return <span className="text-sm text-slate-500 dark:text-slate-400">dati insufficienti (n = {n})</span>
  }
  const range = lo80 != null && hi80 != null ? ` [${fmt(lo80, digits)} – ${fmt(hi80, digits)}]` : ''
  return (
    <span className="inline-flex items-baseline gap-1 text-sm" title="Media, intervallo credibile 80%, osservazioni usate">
      <strong>{fmt(mean, digits)}{unit}</strong>
      <span className="text-slate-500 dark:text-slate-400">{range} n = {n}</span>
    </span>
  )
}
