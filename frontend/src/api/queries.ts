import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { call, type ApiPath, type CallOptions } from './client'

export function useGet(path: ApiPath, o: CallOptions = {}, enabled = true) {
  return useQuery({ queryKey: [path, o.params ?? {}, o.query ?? {}], queryFn: () => call<unknown>('GET', path, o), enabled })
}

/** Mutazione generica: dopo ogni scrittura riallinea tutte le query. */
export function useSend(method: 'POST' | 'PUT' | 'PATCH' | 'DELETE', path: ApiPath) {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: (o: CallOptions = {}) => call<unknown>(method, path, o),
    onSuccess: () => qc.invalidateQueries(),
  })
}
