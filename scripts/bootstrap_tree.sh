#!/usr/bin/env bash
# Crea l'albero di directory e i file vuoti del passo 1. Non sovrascrive file esistenti.
set -euo pipefail

ROOT="${1:-business-brain}"
mkdir -p "$ROOT"
cd "$ROOT"

DIRS=(
  docs
  backend/migrations/versions
  backend/src/brain/core
  backend/src/brain/common
  backend/src/brain/modules
  backend/tests
)

FILES=(
  docker-compose.yml
  .env.example
  Makefile
  docs/DECISIONS.md
  backend/Dockerfile
  backend/pyproject.toml
  backend/alembic.ini
  backend/migrations/env.py
  backend/migrations/script.py.mako
  backend/migrations/versions/core_0001.py
  backend/src/brain/__init__.py
  backend/src/brain/main.py
  backend/src/brain/core/__init__.py
  backend/src/brain/core/db.py
  backend/src/brain/core/config_plane.py
  backend/src/brain/core/registry.py
  backend/src/brain/core/scheduler.py
  backend/src/brain/common/__init__.py
  backend/src/brain/modules/__init__.py
  backend/tests/conftest.py
  backend/tests/test_registry.py
  backend/tests/test_config.py
)

for d in "${DIRS[@]}"; do mkdir -p "$d"; done
for f in "${FILES[@]}"; do [ -e "$f" ] || : > "$f"; done

echo "Creati ${#DIRS[@]} directory e ${#FILES[@]} file in: $(pwd)"
if command -v tree >/dev/null 2>&1; then tree -a -I '.git'; else find . | sort; fi