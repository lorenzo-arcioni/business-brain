import { render, screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { MemoryRouter } from 'react-router-dom'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { BriefingPage } from './BriefingPage'

const ID = '11111111-1111-1111-1111-111111111111'
const BRIEF = {
  generated_at: '2026-12-01T08:00:00Z', today: null, alerts: [], missing: [], health: [],
  actions: [{ id: ID, kind: 'lead_stale', title: 'Ricontatta L1', action: 'Scrivi oggi', rationale: [], expected_value: null, effort_hours: 0.25, confidence: 'alta', blocking: false, score: 3 }],
}

function mockFetch() {
  const fn = vi.fn(async (url: string, _init?: RequestInit) => {
    const body = url.includes('/briefing') ? BRIEF : url.includes('/feedback') ? {} : []
    return new Response(JSON.stringify(body), { status: 200, headers: { 'Content-Type': 'application/json' } })
  })
  vi.stubGlobal('fetch', fn)
  return fn
}

afterEach(() => vi.unstubAllGlobals())

describe('BriefingPage', () => {
  it('«Eseguita» invia il feedback giusto con la nota', async () => {
    const fn = mockFetch()
    const client = new QueryClient({ defaultOptions: { queries: { retry: false } } })
    render(<QueryClientProvider client={client}><MemoryRouter><BriefingPage /></MemoryRouter></QueryClientProvider>)
    const user = userEvent.setup()
    await screen.findByText('Ricontatta L1')
    await user.type(screen.getByLabelText('Nota (facoltativa)'), 'fatto')
    await user.click(screen.getByRole('button', { name: 'Eseguita' }))
    const url = `/api/M12_recommender/recommendations/${ID}/feedback`
    await waitFor(() => expect(fn).toHaveBeenCalledWith(url, expect.objectContaining({ method: 'POST' })))
    const init = fn.mock.calls.find((c) => c[0] === url)?.[1] as unknown as RequestInit
    expect(JSON.parse(String(init.body))).toEqual({ status: 'accepted', note: 'fatto' })
  })
})
