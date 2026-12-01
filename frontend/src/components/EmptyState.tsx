import type { ReactNode } from 'react'

/** Al posto di grafici vuoti: spiega cosa registrare perché la pagina si riempia (12.2). */
export function EmptyState({ title, children, action }: { title: string; children?: ReactNode; action?: ReactNode }) {
  return (
    <div className="rounded-lg border border-dashed border-slate-300 p-6 text-center dark:border-slate-600">
      <h3 className="font-medium">{title}</h3>
      {children && <div className="mx-auto mt-2 max-w-prose text-sm text-slate-600 dark:text-slate-400">{children}</div>}
      {action && <div className="mt-3">{action}</div>}
    </div>
  )
}
