import type { ReactNode } from 'react'
import { ErrorLine } from './ui'

export function Async<T>({ q, children }: { q: { isLoading: boolean; error: unknown; data: T | undefined }; children: (d: T) => ReactNode }) {
  if (q.isLoading) return <p className="text-sm">Caricamento…</p>
  if (q.error) return <ErrorLine error={q.error} />
  return <>{children(q.data as T)}</>
}
