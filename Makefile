.PHONY: up down clean-data ps logs smoke test lint check-repo build k8s-up k8s-down up-obs obs-check backup restore-drill restore-drill-disaster demo-webhook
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
up-obs:
	cp -n .env.example .env || true
	docker compose -f docker-compose.yml -f docker-compose.observability.yml up --build -d
	@echo "Prometheus: http://localhost:9090  Grafana: http://localhost:3000"
obs-check:
	docker run --rm -v "$(CURDIR)/observability:/o:ro" --entrypoint promtool prom/prometheus:v3.0.1 check rules /o/rules.yml
	docker run --rm -v "$(CURDIR)/observability:/o:ro" --entrypoint promtool prom/prometheus:v3.0.1 test rules /o/tests/rules_test.yml
backup:
	sh scripts/backup.sh
restore-drill:
	sh scripts/restore-drill.sh verify
restore-drill-disaster:
	CONFIRM=yes sh scripts/restore-drill.sh disaster
demo-webhook:
	sh scripts/demo-webhook.sh