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
