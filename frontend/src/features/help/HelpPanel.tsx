import { HELP } from './content'

/** Riquadro comprimibile «Come funziona questa pagina». I testi stanno in content.ts. */
export function HelpPanel({ id }: { id: string }) {
  const h = HELP[id]
  if (!h) return null
  return (
    <details className="rounded-lg border border-indigo-200 bg-indigo-50 p-3 text-sm dark:border-indigo-900 dark:bg-indigo-950/40">
      <summary className="cursor-pointer font-medium">Come funziona questa pagina</summary>
      <div className="mt-2 space-y-2">
        <p>{h.what}</p>
        <p><strong>Da dove vengono i dati.</strong> {h.data}</p>
        <p><strong>Quando si aggiorna.</strong> {h.when}</p>
        {h.tips.length > 0 && (
          <ul className="list-disc space-y-1 pl-5">
            {h.tips.map((t) => <li key={t}>{t}</li>)}
          </ul>
        )}
      </div>
    </details>
  )
}
