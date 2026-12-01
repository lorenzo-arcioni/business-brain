import { useConfigSchema, useConfigValues, useModules, useSaveConfig } from '../../api/hooks'
import type { FieldDef } from '../../api/configSchema'
import { Card } from '../../components/Card'
import { ConfigForm } from '../../components/ConfigForm'
import { EmptyState } from '../../components/EmptyState'
import { ErrorLine } from '../../components/ui'

export function ParamsTab() {
  const schema = useConfigSchema()
  const values = useConfigValues()
  const modules = useModules()
  const save = useSaveConfig()
  if (schema.isLoading || values.isLoading) return <p>Caricamento…</p>
  if (schema.error || values.error) return <ErrorLine error={schema.error ?? values.error} />
  const fields = schema.data ?? []
  if (fields.length === 0)
    return <EmptyState title="Nessun parametro configurabile">GET /api/config/schema non ha restituito parametri: controlla che almeno un modulo sia abilitato.</EmptyState>
  const byModule = fields.reduce<Record<string, FieldDef[]>>((acc, f) => {
    ;(acc[f.module] ??= []).push(f)
    return acc
  }, {})
  const nameOf = (id: string) => modules.data?.find((m) => m.id === id)?.name ?? (id || 'Generale')
  return (
    <div className="space-y-4">
      {Object.entries(byModule).map(([id, fs]) => (
        <Card key={id} title={`${nameOf(id)}${id ? ` (${id})` : ''}`}>
          <ConfigForm
            fields={fs}
            values={values.data ?? {}}
            onSave={(key, value, reason, confirm) => save.mutateAsync({ key, value, reason, confirm })}
          />
        </Card>
      ))}
    </div>
  )
}
