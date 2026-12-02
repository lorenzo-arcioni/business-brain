#!/usr/bin/env bash
# Passo 6a: pannelli «Come funziona questa pagina» in ogni pagina.
# Da lanciare dalla radice del repo. Crea 3 file nuovi in frontend/src/features/help/
# (se esistono già li lascia, usa FORCE=1 per sovrascrivere) e inserisce
# <HelpPanel id="..."/> sotto il titolo di ogni pagina (idempotente).
set -euo pipefail

D=frontend/src/features/help
mkdir -p "$D"

w() { # w <file>  (contenuto da stdin)
  if [ -e "$1" ] && [ "${FORCE:-0}" != "1" ]; then
    echo "salto $1 (esiste, usa FORCE=1)"; cat >/dev/null
  else
    cat >"$1"; echo "scritto $1"
  fi
}

w "$D/content.ts" <<'EOF'
// Testi di aiuto delle pagine. Si modificano qui, senza toccare i componenti.
export interface HelpEntry {
  what: string // cosa fa la pagina
  data: string // da dove arrivano i dati
  when: string // quando si aggiorna
  tips: string[] // regole e consigli pratici
}

export const HELP: Record<string, HelpEntry> = {
  briefing: {
    what: "È la pagina di partenza: riassume le ore consigliate di oggi, fino a 3 azioni in ordine di priorità, gli allarmi, lo stato dei moduli e un dato mancante da registrare.",
    data: "Le card le producono i moduli (Funnel, Capacità, Fisco). Il Recommendation Engine le ordina per valore atteso diviso sforzo, toglie i duplicati e scarta le scadute.",
    when: "Si rigenera ogni giorno alle 05:45, oppure subito con «Ricalcola» in Impostazioni → Moduli.",
    tips: [
      "«Eseguita», «Ignorata» e «Non d'accordo» registrano il feedback e creano una voce nel Journal.",
      "Una card ignorata o rifiutata non ricompare per 14 giorni; una eseguita non si ripete per 7.",
      "«Perché?» mostra le evidenze con il loro intervallo e il numero di osservazioni.",
      "Le card «bloccanti» (bordo rosso) stanno sempre in cima.",
      "Con pochi dati vedi solo il piano calcolato dalle regole e card «dato mancante»: dicono cosa registrare.",
    ],
  },
  oggi: {
    what: "Mostra il piano ore del giorno e contiene il modulo di fine giornata per registrare le ore lavorate.",
    data: "Il piano usa regole, non un ottimizzatore: ore consigliate del giorno della settimana (Parametri → Capacità), meno lezioni di oggi, preparazione e amministrazione. Il resto va ai contenuti, fino al traguardo settimanale.",
    when: "Il piano si ricalcola ogni giorno alle 04:00. Se cambi parametri o lezioni e non vedi la differenza, premi «Ricalcola» in Impostazioni → Moduli.",
    tips: [
      "Le ore di una lezione si contano una volta sola, anche se è di gruppo.",
      "Il piano non supera mai le ore massime del giorno; in un giorno di riposo è a zero e le lezioni già fissate generano un avviso.",
      "Se la media delle ore registrate supera per 3 settimane le ore consigliate, i contenuti di oggi vanno a zero (guardrail di benessere).",
      "Fine giornata: una cifra per categoria più l'energia da 1 a 5. Salvare di nuovo lo stesso giorno sostituisce le cifre di quel giorno.",
      "Lo stesso modulo è raggiungibile ovunque con il pulsante «+ Ore» in alto.",
    ],
  },
  studenti: {
    what: "È l'anagrafica del lavoro: studenti, lezioni, richieste di lezione, pagamenti e fatture. Tutti gli altri moduli leggono da qui.",
    data: "Li inserisci tu, oppure li importi da calendario (ICS) e CSV in Impostazioni → Import. Nome, telefono ed email sono cifrati: nelle liste compare solo lo pseudonimo.",
    when: "Subito: ogni scrittura è immediata. I modelli (funnel, domanda, fisco) ne tengono conto al ricalcolo successivo.",
    tips: [
      "Studenti: prima crei la persona, poi la rendi studente scegliendo il segmento. Una persona può essere prima lead e poi studente senza duplicati.",
      "Lezioni: le ore insegnate contano una volta per lezione; il dovuto è la somma dei prezzi dei partecipanti presenti (le assenze senza avviso solo se il parametro «charge_no_show» è acceso).",
      "Una lezione si chiude solo indicando l'esito di ogni partecipante: presente, assente senza avviso, annullata.",
      "Richieste: registrale tutte, anche quelle rifiutate. La domanda è la somma delle ore richieste qualunque sia l'esito, così non cala quando sei saturo. Il rifiuto richiede un motivo; le richieste aperte scadono dopo 14 giorni.",
      "Pagamenti: contano per data di incasso (criterio di cassa), non per data di lezione. Sono la base del tracker fiscale.",
    ],
  },
  lead: {
    what: "Mostra da quali fonti arrivano i contatti e quanto convertono: lead → lezione di prova → studente pagante. Contiene anche l'elenco dei lead e dei video.",
    data: "Dai lead che registri nella scheda «Lead» e dai loro eventi (contattato, prova, iscritto, perso). Lo stato di un lead si deduce dalle date degli eventi.",
    when: "I tassi si ricalcolano ogni giorno alle 05:30 o con «Ricalcola» in Impostazioni → Moduli. L'elenco dei lead è sempre aggiornato.",
    tips: [
      "Ogni tasso è una stima con intervallo all'80%: più prove ci sono, più l'intervallo si stringe.",
      "Sotto 10 prove per fonte e segmento compare «dati insufficienti» invece di un numero.",
      "Un lead entra nel primo tasso solo dopo 14 giorni dalla creazione (o se è già risolto), e nel secondo dopo 21 giorni dalla prova.",
      "«Lead fermi»: senza prova, non persi, senza contatto da più di 5 giorni; al massimo 3 card nel briefing.",
      "Collegare un lead al video di provenienza non cambia i tassi in questa versione, ma conserva il dato per l'analisi dei contenuti.",
    ],
  },
  domanda: {
    what: "Previsione delle ore di lezione richieste nelle prossime 8 settimane, per segmento, messa a confronto con la tua capacità.",
    data: "Dalle richieste di lezione (qualunque esito) e dal calendario accademico. Il livello è una media mobile esponenziale delle ore destagionalizzate; la previsione è livello × moltiplicatore stagionale della settimana.",
    when: "Ogni giorno alle 05:00 o con «Ricalcola». Servono almeno 6 settimane con dati, altrimenti la previsione non compare.",
    tips: [
      "Il target sono le ore richieste, non quelle svolte: così la domanda non sembra calare quando sei pieno.",
      "Per ogni settimana vedi tre valori: 10° percentile (scenario basso), mediano (il più probabile) e 90° percentile (scenario alto).",
      "I moltiplicatori stagionali partono da 1,0 e vanno corretti nel calendario accademico: finché sono tutti 1,0 la previsione non ha stagionalità.",
      "Se la domanda prevista (scenario basso) supera la capacità, compare una card sul prezzo o sulla selezione; se anche lo scenario alto è molto sotto la capacità, una card suggerisce di dedicare più ore a contenuti e promozione.",
    ],
  },
  fisco: {
    what: "Traccia quanto hai incassato nell'anno, quanto accantonare e quanto è probabile superare le soglie del regime forfettario.",
    data: "Dai pagamenti registrati, per data di incasso nell'anno solare. La proiezione a fine anno è un bootstrap sui totali settimanali delle ultime 8 settimane.",
    when: "Ogni giorno alle 04:30 o con «Ricalcola».",
    tips: [
      "L'accantonamento = ricavi × coefficiente di redditività × (aliquota imposta + aliquota contributi). Finché coefficiente e aliquote non sono impostati in Impostazioni → Parametri, non viene calcolato.",
      "I valori fiscali di fabbrica sono ipotesi: confermali con il commercialista.",
      "Gli allarmi scattano al 70%, 90% e 100% della soglia di permanenza e quando lo scenario alto (90°) la supera.",
      "Senza incassi recenti la proiezione risulta non disponibile: nessun numero inventato.",
      "È uno strumento di pianificazione, non consulenza fiscale.",
    ],
  },
  journal: {
    what: "Il diario delle decisioni: annoti cosa hai deciso e con quale probabilità pensi che funzioni, poi registri l'esito e misuri quanto ci azzecchi.",
    data: "Le decisioni inserite a mano più quelle create automaticamente quando dai un feedback a una card del briefing.",
    when: "Subito. La calibrazione si ricalcola a ogni visita.",
    tips: [
      "Il punteggio di Brier va da 0 (perfetto) a 1; scegliere sempre 50% vale 0,25. Più è basso, meglio sei calibrato.",
      "Conta solo per le decisioni chiuse che hanno una probabilità indicata; il numero di decisioni usate è sempre mostrato.",
      "Le voci nate da un feedback alle card non hanno esito da chiudere (nella colonna Esito vedi «—»).",
      "Con poche decisioni il punteggio è rumoroso: non trarne conclusioni prima di una decina di esiti.",
    ],
  },
  impostazioni: {
    what: "Qui cambi il comportamento del sistema senza toccare il codice: parametri, moduli, tassonomie, import.",
    data: "Parametri e storico stanno nel database; le schede si generano dagli schemi dichiarati dai moduli.",
    when: "Le modifiche si salvano subito, ma i calcoli le usano al ricalcolo successivo («Ricalcola» in Moduli, oppure il job notturno).",
    tips: [
      "Parametri: ogni modifica crea una versione. I valori marcati [IPOTESI] sono punti di partenza da confermare, soprattutto quelli fiscali.",
      "I parametri «pericolosi» chiedono una conferma esplicita.",
      "Moduli: «Ricalcola» esegue subito il job del modulo. Spegnere un modulo spegne a cascata chi dipende da lui: prima di confermare vedi l'elenco.",
      "Storico: puoi ripristinare un singolo parametro a una versione precedente o al valore di fabbrica, indicando il motivo.",
      "Tassonomie: segmenti, fonti, formati e motivi si archiviano, non si cancellano. Un codice archiviato resta valido dove è già usato.",
      "Import: l'ICS è idempotente (reimportare lo stesso file non crea doppioni); il CSV dei pagamenti ha un'anteprima senza scrittura.",
    ],
  },
}
EOF

w "$D/HelpPanel.tsx" <<'EOF'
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
EOF

w "$D/HelpPanel.test.tsx" <<'EOF'
import { render, screen } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { HelpPanel } from './HelpPanel'
import { HELP } from './content'

describe('HelpPanel', () => {
  it('mostra titolo e testi della pagina', () => {
    render(<HelpPanel id="briefing" />)
    expect(screen.getByText('Come funziona questa pagina')).toBeTruthy()
    expect(screen.getByText(HELP['briefing']!.what)).toBeTruthy()
  })
  it('non mostra nulla per un id sconosciuto', () => {
    const { container } = render(<HelpPanel id="non-esiste" />)
    expect(container.innerHTML).toBe('')
  })
})
EOF

# Inserisce import e <HelpPanel/> sotto l'<h1> di ogni pagina (idempotente).
node - <<'JS'
const fs = require('fs')
const pages = {
  'briefing/BriefingPage.tsx': 'briefing',
  'today/TodayPage.tsx': 'oggi',
  'crm/StudentsPage.tsx': 'studenti',
  'funnel/FunnelPage.tsx': 'lead',
  'demand/DemandPage.tsx': 'domanda',
  'fiscal/FiscalPage.tsx': 'fisco',
  'journal/JournalPage.tsx': 'journal',
  'settings/SettingsPage.tsx': 'impostazioni',
}
for (const [f, id] of Object.entries(pages)) {
  const p = `frontend/src/features/${f}`
  let s = fs.readFileSync(p, 'utf8')
  if (s.includes('HelpPanel')) { console.log('già fatto:', f); continue }
  const m = s.match(/^(\s*)<h1 className="text-xl font-semibold">.*<\/h1>\n/m)
  if (!m) { console.log('ATTENZIONE h1 non trovato:', f); continue }
  s = s.replace(m[0], m[0] + `${m[1]}<HelpPanel id="${id}" />\n`)
  s = s.replace(/^import /m, "import { HelpPanel } from '../help/HelpPanel'\nimport ")
  fs.writeFileSync(p, s)
  console.log('aggiornato:', f)
}
JS

echo
echo "Fatto. Verifica con: cd frontend && npm test && npm run build"