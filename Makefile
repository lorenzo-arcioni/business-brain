.PHONY: up down test lock test-local gen-api front-build

up:
	docker compose up -d --build

down:
	docker compose down

test:
	docker compose run --rm --no-deps app pytest -q

lock:
	cd backend && uv lock

test-local:
	cd backend && uv run pytest

gen-api: ## Genera src/api/schema.d.ts dal backend acceso
	cd frontend && npm install && npm run gen-api

front-build: ## Compila il frontend
	cd frontend && npm install && npm run build