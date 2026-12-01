import { render, screen } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { describe, expect, it, vi } from 'vitest'
import { ApiError } from '../api/client'
import type { FieldDef } from '../api/configSchema'
import { ConfigForm } from './ConfigForm'

const mk = (o: Partial<FieldDef>): FieldDef => ({
  key: 'M00.x', module: 'M00', label: 'Campo', group: 'Generale', unit: '', help: '', kind: 'float', itemKind: 'float',
  options: null, nullable: false, widget: '', dangerous: false, sensitive: false, default: null, ...o,
})
const optional = mk({ key: 'M09_fiscal.manual_cap', label: 'Tetto manuale', nullable: true })
const hours = mk({ key: 'M08_capacity.hours_per_video', label: 'Ore per video', default: 6 })

async function fill(label: string, text: string, reason?: string) {
  const user = userEvent.setup()
  const input = screen.getByLabelText(label)
  await user.clear(input)
  await user.type(input, text)
  if (reason) await user.type(screen.getByLabelText('Motivo della modifica'), reason)
  await user.click(screen.getByRole('button', { name: 'Salva modifiche' }))
}

describe('ConfigForm', () => {
  it('mostra «non impostato» per un parametro None e lo invia con il motivo', async () => {
    const onSave = vi.fn().mockResolvedValue(undefined)
    render(<ConfigForm fields={[optional]} values={{ [optional.key]: null }} onSave={onSave} />)
    expect(screen.getByText('non impostato')).toBeTruthy()
    expect((screen.getByLabelText('Tetto manuale') as HTMLInputElement).value).toBe('')
    await fill('Tetto manuale', '5', 'taratura')
    expect(onSave).toHaveBeenCalledWith(optional.key, 5, 'taratura', false)
  })

  it('mostra sul campo l’errore 422 del backend', async () => {
    const onSave = vi.fn().mockRejectedValue(new ApiError(422, 'Dati non validi', { value: 'Deve essere al massimo 40' }))
    render(<ConfigForm fields={[hours]} values={{ [hours.key]: 6 }} onSave={onSave} />)
    await fill('Ore per video', '99', 'prova')
    expect(await screen.findByText('Deve essere al massimo 40')).toBeTruthy()
  })

  it('non invia senza motivo', async () => {
    const onSave = vi.fn()
    render(<ConfigForm fields={[hours]} values={{ [hours.key]: 6 }} onSave={onSave} />)
    await fill('Ore per video', '8')
    expect(await screen.findByText('Indica il motivo della modifica.')).toBeTruthy()
    expect(onSave).not.toHaveBeenCalled()
  })
})
