import type { Point } from './series'

const W = 640, H = 220, L = 40, R = 10, T = 10, B = 28

export function QuantileChart({ name, points, unit = 'h' }: { name: string; points: Point[]; unit?: string }) {
  const max = Math.max(1, ...points.flatMap((p) => [p.hi ?? p.mid, p.mid, p.cap ?? 0])) * 1.1
  const x = (i: number) => L + (points.length > 1 ? (i * (W - L - R)) / (points.length - 1) : (W - L - R) / 2)
  const y = (v: number) => T + (H - T - B) * (1 - v / max)
  const band = points.every((p) => p.lo !== null && p.hi !== null)
  const top = points.map((p, i) => `${x(i)},${y(p.hi ?? p.mid)}`)
  const bottom = points.map((p, i) => `${x(i)},${y(p.lo ?? p.mid)}`).reverse()
  const caps = points.flatMap((p, i) => (p.cap !== null ? [`${x(i)},${y(p.cap)}`] : []))
  const step = Math.ceil(points.length / 8)
  return (
    <figure className="space-y-1">
      <figcaption className="text-sm font-medium">{name}</figcaption>
      <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label={`Previsione ${name}`} className="w-full">
        {[0, max / 2, max].map((v) => (
          <g key={v}>
            <line x1={L} x2={W - R} y1={y(v)} y2={y(v)} className="stroke-slate-300 dark:stroke-slate-600" />
            <text x={L - 4} y={y(v) + 4} textAnchor="end" className="fill-slate-500 text-[10px] dark:fill-slate-400">{Math.round(v)}</text>
          </g>
        ))}
        {band && <polygon points={[...top, ...bottom].join(' ')} className="fill-indigo-200 dark:fill-indigo-900" />}
        <polyline points={points.map((p, i) => `${x(i)},${y(p.mid)}`).join(' ')} fill="none" className="stroke-indigo-600 dark:stroke-indigo-400" strokeWidth={2} />
        {caps.length > 1 && <polyline points={caps.join(' ')} fill="none" strokeDasharray="5 4" className="stroke-red-500" strokeWidth={1.5} />}
        {points.map((p, i) => i % step === 0 && (
          <text key={p.x} x={x(i)} y={H - 10} textAnchor="middle" className="fill-slate-500 text-[10px] dark:fill-slate-400">{p.x.slice(5)}</text>
        ))}
      </svg>
      <p className="text-xs opacity-70">Linea: valore centrale ({unit}). Banda: intervallo 80%.{caps.length > 1 ? ' Tratteggio rosso: capacità.' : ''}</p>
    </figure>
  )
}
