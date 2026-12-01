// Pagine segnaposto: le riempie il passo 5b. Spiegano già cosa registrare (12.2).
import { Link } from 'react-router-dom'
import { Card } from '../components/Card'
import { EmptyState } from '../components/EmptyState'

export const PLACEHOLDERS: Record<string, { title: string; what: string }> = {
  '/': { title: 'Briefing', what: 'Il briefing mostra le ore di oggi, le 3 azioni, gli allarmi e i dati mancanti. Per alimentarlo registra le ore di ieri con «+ Ore», inserisci lead, lezioni e pagamenti.' },
  '/oggi': { title: 'Oggi', what: 'Piano ore del giorno e modulo di fine giornata. Per vederlo serve almeno qualche giorno di ore registrate con «+ Ore» e le lezioni in calendario.' },
  '/studenti': { title: 'Studenti', what: 'Studenti, lezioni, richieste, pagamenti e fatture. Inizia registrando le persone, poi gli studenti e le lezioni svolte.' },
  '/lead': { title: 'Lead e funnel', what: 'Tassi per fonte con intervallo. Registra i lead con la fonte e i loro eventi (contatto, prova, iscrizione).' },
  '/domanda': { title: 'Domanda e capacità', what: 'Previsione a 8 settimane contro la capacità. Servono lezioni passate (anche importate da calendario) e le ore registrate.' },
  '/fisco': { title: 'Fisco', what: 'Incassato, accantonamento, proiezione e soglie. Registra i pagamenti e verifica coefficiente e aliquote in Impostazioni.' },
  '/journal': { title: 'Journal', what: 'Decisioni, esiti e calibrazione (Brier). Registra le decisioni con una probabilità prevista e la data di verifica.' },
}

export function PlaceholderPage({ path }: { path: string }) {
  const p = PLACEHOLDERS[path]
  return (
    <Card title={p?.title ?? 'Pagina non trovata'}>
      <EmptyState title={p ? 'Pagina in arrivo' : 'Questa pagina non esiste'} action={<Link className="text-indigo-600 underline dark:text-indigo-400" to="/impostazioni">Vai alle impostazioni</Link>}>
        {p?.what ?? 'Usa il menu per tornare a una pagina esistente.'}
      </EmptyState>
    </Card>
  )
}
