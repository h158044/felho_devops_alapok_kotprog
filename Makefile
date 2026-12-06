.PHONY: up down clean-data ps logs smoke test lint check-repo build k8s-up k8s-down
up:
	cp -n .env.example .env || true
	docker compose up --build -d
	@echo "Indul. Ellenőrzés: make smoke"
down:
	docker compose down
clean-data:
	docker compose down -v
ps:
	docker compose ps
logs:
	docker compose logs -f api worker
smoke:
	sh scripts/smoke.sh
test:
	cd services/api && pytest --cov=watchdog --cov-fail-under=70 -q
lint:
	cd services/api && ruff check . && ruff format --check . && mypy watchdog
check-repo:
	sh scripts/check-repo.sh
build:
	docker build -t watchdog:dev services/api
k8s-up:
	./scripts/k8s-up.sh
k8s-down:
	kind delete cluster --name watchdog