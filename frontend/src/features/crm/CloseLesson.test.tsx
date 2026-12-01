import { render, screen } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { describe, expect, it, vi } from 'vitest'
import { CloseLesson } from './CloseLesson'

const parts = [{ id: 'a', label: 'Anna' }, { id: 'b', label: 'Marco' }]

describe('CloseLesson', () => {
  it('blocca l’invio senza esiti', async () => {
    const onSubmit = vi.fn()
    render(<CloseLesson participants={parts} onSubmit={onSubmit} />)
    await userEvent.setup().click(screen.getByRole('button', { name: 'Chiudi lezione' }))
    expect(onSubmit).not.toHaveBeenCalled()
    expect(await screen.findByText('Indica l’esito di ogni partecipante.')).toBeTruthy()
  })

  it('invia gli esiti per ogni partecipante', async () => {
    const onSubmit = vi.fn()
    const user = userEvent.setup()
    render(<CloseLesson participants={parts} onSubmit={onSubmit} />)
    await user.selectOptions(screen.getByLabelText('Anna'), 'attended')
    await user.selectOptions(screen.getByLabelText('Marco'), 'no_show')
    await user.click(screen.getByRole('button', { name: 'Chiudi lezione' }))
    expect(onSubmit).toHaveBeenCalledWith({ a: 'attended', b: 'no_show' })
  })
})
