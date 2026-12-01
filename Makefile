.PHONY: up down test lock test-local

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