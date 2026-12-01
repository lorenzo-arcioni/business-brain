import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { call, type Schemas } from './client'
import { parseSchema } from './configSchema'
import { parseConfigValues, parseHistory, parseModules, parseTaxonomies } from './shape'

export const useModules = () =>
  useQuery({ queryKey: ['modules'], queryFn: async () => parseModules(await call('GET', '/api/modules')) })

export const useConfigSchema = () =>
  useQuery({ queryKey: ['config', 'schema'], queryFn: async () => parseSchema(await call('GET', '/api/config/schema')), staleTime: Infinity })

export const useConfigValues = () =>
  useQuery({ queryKey: ['config', 'values'], queryFn: async () => parseConfigValues(await call('GET', '/api/config')) })

export const useHistory = () =>
  useQuery({ queryKey: ['config', 'history'], queryFn: async () => parseHistory(await call('GET', '/api/config/history')) })

export const useTaxonomies = (kind: string) =>
  useQuery({
    queryKey: ['taxonomies'],
    queryFn: async () => parseTaxonomies(await call('GET', '/api/M02_crm/taxonomies')),
    select: (rows) => rows.filter((t) => t.kind === kind && !t.archived),
  })

function useAfterConfigChange() {
  const qc = useQueryClient()
  return () => qc.invalidateQueries()
}

export function useSaveConfig() {
  const done = useAfterConfigChange()
  return useMutation({
    mutationFn: (a: { key: string; value: unknown; reason: string; confirm: boolean }) => {
      const body: Schemas['ConfigUpdate'] = { value: a.value, reason: a.reason, confirm: a.confirm }
      return call('PUT', '/api/config/{key}', { params: { key: a.key }, body })
    },
    onSuccess: done,
  })
}

export function useRollback() {
  const done = useAfterConfigChange()
  return useMutation({
    mutationFn: (a: { key: string; toVersion: number | null; reason: string }) => {
      const body: Schemas['RollbackBody'] = {
        key: a.key,
        reason: a.reason,
        confirm: true,
        to_version: a.toVersion,
        to_default: a.toVersion === null,
      }
      return call('POST', '/api/config/rollback', { body })
    },
    onSuccess: done,
  })
}

export function useRunModule() {
  const done = useAfterConfigChange()
  return useMutation({
    mutationFn: (id: string) => call('POST', '/api/modules/{module_id}/run', { params: { module_id: id } }),
    onSuccess: done,
  })
}

export function useToggleModule() {
  const done = useAfterConfigChange()
  return useMutation({
    mutationFn: (a: { id: string; enable: boolean }) =>
      call('POST', a.enable ? '/api/modules/{module_id}/enable' : '/api/modules/{module_id}/disable', { params: { module_id: a.id } }),
    onSuccess: done,
  })
}
