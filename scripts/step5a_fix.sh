#!/usr/bin/env bash
# Passo 5a: correzioni dopo la verifica sul backend reale.
set -euo pipefail
cd "$(dirname "$0")/.."

cat > backend/src/brain/core/static.py <<'EOF'
"""File statici del frontend con fallback a index.html per le rotte della SPA."""
from starlette.exceptions import HTTPException as StarletteHTTPException
from starlette.responses import Response
from starlette.staticfiles import StaticFiles
from starlette.types import Scope


class SPAStaticFiles(StaticFiles):
    async def get_response(self, path: str, scope: Scope) -> Response:
        try:
            return await super().get_response(path, scope)
        except StarletteHTTPException as e:
            if e.status_code != 404 or path.startswith("api/"):
                raise
            return await super().get_response("index.html", scope)
EOF
echo "scritto: backend/src/brain/core/static.py"

python3 - <<'PY'
import re, pathlib
F = pathlib.Path("frontend/src")
def sub(rel, old, new, regex=False):
    p = F / rel
    t = p.read_text(encoding="utf-8")
    if new in t:
        print("già applicato:", rel); return
    if regex:
        t2, n = re.subn(old, lambda _m: new, t, count=1, flags=re.S)
        ok = n == 1
    else:
        ok = old in t
        t2 = t.replace(old, new, 1)
    if not ok:
        print("NON TROVATO:", rel, "->", old[:50].replace("\n", " ")); return
    p.write_text(t2, encoding="utf-8"); print("modificato:", rel)

# 1) $defs per modulo
sub("api/configSchema.ts", "out.push(buildField(`${k}.${pk}`, pv, raw))", "out.push(buildField(`${k}.${pk}`, pv, node))")

# 2) storico: config_version, new_value, old_value
sub("api/shape.ts", "  version: number | null\n  value: unknown\n  reason: string",
    "  version: number | null\n  value: unknown\n  old: unknown\n  reason: string")
sub("api/shape.ts",
    "    version: typeof r['version'] === 'number' ? r['version'] : null,\n    value: r['value'] ?? r['old_value'] ?? r['previous_value'] ?? r['new_value'] ?? null,",
    "    version: typeof r['config_version'] === 'number' ? r['config_version'] : null,\n    value: r['new_value'] ?? null,\n    old: r['old_value'] ?? null,")
sub("features/settings/HistoryTab.tsx", "header: 'Valore'", "header: 'Nuovo valore'")
sub("features/settings/HistoryTab.tsx",
    "          { key: 'why',",
    "          { key: 'old', header: 'Prima', cell: (r) => <code className=\"text-xs\">{show(r.old)}</code> },\n          { key: 'why',")
sub("features/settings/HistoryTab.tsx", ">Ripristina</button>", ">Ripristina questo valore</button>")
sub("features/settings/HistoryTab.tsx", "`versione ${r.version}`", "`il valore della modifica ${r.version}`")

# 3) QuickIn e RollbackBody con i tipi generati
sub("features/shell/QuickLog.tsx",
    "    // QuickIn non ha un campo categoria: `hours` è la mappa categoria → ore (verificare con schema.d.ts).\n", "")
sub("features/shell/QuickLog.tsx",
    "const body = { log_on: day, hours: Object.fromEntries(parsed), energy: energy ? Number(energy) : null, note: note || null } as unknown as Schemas['QuickIn']",
    "const body: Schemas['QuickIn'] = { log_on: day, hours: Object.fromEntries(parsed), energy: energy ? Number(energy) : null, note: note || null }")
sub("api/hooks.ts",
    "      const body = {\n        key: a.key,\n        reason: a.reason,\n        confirm: true,\n        ...(a.toVersion !== null ? { to_version: a.toVersion } : { to_default: true }),\n      } as Schemas['RollbackBody']",
    "      const body: Schemas['RollbackBody'] = {\n        key: a.key,\n        reason: a.reason,\n        confirm: true,\n        to_version: a.toVersion,\n        to_default: a.toVersion === null,\n      }")

# 4) anteprima a cascata (dry_run) prima di spegnere un modulo
sub("features/settings/ModulesTab.tsx", "import { useState } from 'react'\n",
    "import { useState } from 'react'\nimport { call } from '../../api/client'\n")
sub("features/settings/ModulesTab.tsx", r"  function onToggle\(m: ModuleInfo\) \{.*?\n  \}\n",
"""  async function onToggle(m: ModuleInfo) {
    setMsg('')
    if (m.enabled) {
      try {
        const p = await call<{ impact?: string[] }>('POST', '/api/modules/{module_id}/disable', { params: { module_id: m.id }, query: { dry_run: true } })
        const impact = p.impact ?? []
        const text = impact.length > 0 ? `Spegnere ${m.name}? Si spegneranno anche: ${impact.join(', ')}.` : `Spegnere ${m.name}?`
        if (!window.confirm(text)) return
      } catch (e) {
        return setMsg(e instanceof Error ? e.message : 'Anteprima non riuscita.')
      }
    }
    toggle.mutate({ id: m.id, enable: !m.enabled }, { onSuccess: () => setMsg(`${m.name}: ${m.enabled ? 'spento' : 'acceso'}.`) })
  }
""", regex=True)

# 5) docs/DECISIONS.md
p = pathlib.Path("docs/DECISIONS.md"); lines = p.read_text(encoding="utf-8").splitlines()
new = {
 "P5a-3": "| P5a-3 | Le risposte di config e moduli sono dict liberi in OpenAPI: lettura difensiva in `api/shape.ts` e `api/configSchema.ts`, verificata sul codice del backend. I corpi delle richieste usano i tipi di `schema.d.ts`. | Tipi scritti a mano | Vieta 17.7; passare ai tipi generati se il backend dichiara `response_model`. |",
 "P5a-4": "| P5a-4 | Il montaggio statico esiste già in `main.py` (`settings.static_dir`); aggiunta `SPAStaticFiles` (`core/static.py`) per il fallback a `index.html` sulle rotte del frontend. Build a mano con `npm run build`; proxy `/api` di Vite in sviluppo. | Catch-all `mount_spa` | Riusa il montaggio esistente, nessun cambio al Dockerfile. |",
 "P5a-7": "| P5a-7 | Inserimento rapido: `QuickIn.hours` è `dict[str, float]` (categoria→ore); categorie dalla tassonomia `time_category`. | Una sola cifra | 10.1 e 17.7: una cifra per categoria. |",
 "P5a-8": "| P5a-8 | Ripristino: `to_version` = `config_version` della riga di storico (dà il nuovo valore di quella modifica); «valore di fabbrica» = `to_default`. | Calcolare il valore nel client | Semantica di `ConfigPlane.value_at`. |",
}
out = [new.get(next((k for k in new if l.startswith(f"| {k} |")), ""), l) for l in lines]
if not any(l.startswith("| P5a-11 |") for l in out):
    out.append("| P5a-11 | Spegnere un modulo mostra prima l'impatto a cascata (`dry_run=true`) nel confirm. | Confirm generico | Anteprima di 5.3 già offerta dal backend. |")
p.write_text("\n".join(out) + "\n", encoding="utf-8"); print("modificato: docs/DECISIONS.md")
PY

# FINE SCRIPT