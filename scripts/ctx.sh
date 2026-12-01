#!/usr/bin/env bash
# Uso:
#   scripts/ctx.sh map                 -> scrive CONTEXT_MAP.md (mappa compatta)
#   scripts/ctx.sh pack <pattern>...   -> scrive context_pack.txt con i file che combaciano
#   scripts/ctx.sh changed             -> file modificati rispetto all'ultimo commit
set -euo pipefail
cd "$(dirname "$0")/.."

# File sorgente tracciati da git: esclude node_modules, dist, lock, schema generato, binari
files() {
  git ls-files | grep -Ev '(^|/)(node_modules|dist|\.venv|__pycache__)/|\.lock$|package-lock\.json$|schema\.d\.ts$|\.(png|jpg|svg|ico|woff2?)$|\.bak$' \
    | grep -E '\.(py|ts|tsx|sh|toml|yml|yaml|json|md)$|Dockerfile|Makefile|\.env\.example$'
}

case "${1:-}" in
map)
  {
    echo "# Mappa del progetto ($(date +%F))"
    echo; echo "## Albero"; echo '```'; files | sort; echo '```'
    echo; echo "## Simboli (senza corpo)"
    for f in $(files | grep -E '\.py$'); do
      s=$(grep -nE '^(class |def |async def |@router\.|[A-Za-z_]+ = Table\()' "$f" | cut -c1-150 || true)
      [ -n "$s" ] && { echo "### $f"; echo '```'; echo "$s"; echo '```'; }
    done
    for f in $(files | grep -E '\.tsx?$'); do
      s=$(grep -nE '^(export |interface |type |function |const [A-Z][A-Za-z]+ = )' "$f" | cut -c1-150 || true)
      [ -n "$s" ] && { echo "### $f"; echo '```'; echo "$s"; echo '```'; }
    done
  } > CONTEXT_MAP.md
  echo "CONTEXT_MAP.md: $(wc -c < CONTEXT_MAP.md) byte (~$(( $(wc -c < CONTEXT_MAP.md) / 4 )) token)"
  ;;
pack)
  shift
  [ $# -gt 0 ] || { echo "Indica almeno un pattern (es. m02_crm LessonsPanel)"; exit 1; }
  re=$(IFS='|'; echo "$*")
  {
    for f in $(files | grep -E "$re"); do
      echo "=== FILE: $f ==="; cat "$f"; echo
    done
  } > context_pack.txt
  echo "context_pack.txt: $(wc -c < context_pack.txt) byte (~$(( $(wc -c < context_pack.txt) / 4 )) token)"
  ;;
changed)
  git diff --name-only HEAD | sed 's/^/modificato: /'
  ;;
*) echo "Uso: $0 map | pack <pattern>... | changed"; exit 1;;
esac