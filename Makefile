# Bindplane demo lab. Infrastructure-owned skeleton; other owners add make/<owner>.mk.
export PATH := $(HOME)/.local/bin:$(PATH)
export DOCKER_CONTEXT := colima-bdl-lab
export COMPOSE_PROJECT_NAME := bdl
export BDL_ROOT := $(CURDIR)
SHELL := /bin/bash
PROFILES ?=
export PROFILES
# every profile used by any module; used by down/ps/logs/reset so profiled services are never missed (project bdl only)
ALL_PROFILES := splunk storage fleet rehydrate scenario
COMPOSE := scripts/compose.sh

.DEFAULT_GOAL := help
.PHONY: help colima-up colima-down setup env up down reset status ps logs doctor guard ensure-network up-core

help: ## list targets
	@grep -hE '^[a-zA-Z_%-]+:.*## ' $(MAKEFILE_LIST) | sort | awk -F':.*## ' '{printf "  %-18s %s\n",$$1,$$2}'

# Fail fast unless context + daemon belong to the bdl-lab profile.
guard:
	@docker context inspect $(DOCKER_CONTEXT) >/dev/null 2>&1 || { echo "FAIL: docker context $(DOCKER_CONTEXT) missing (make colima-up)"; exit 1; }
	@[ "$$(docker info --format '{{.Name}}' 2>/dev/null)" = "colima-bdl-lab" ] || { echo "FAIL: daemon is not colima-bdl-lab (make colima-up)"; exit 1; }

colima-up: ## create/start Colima profile bdl-lab (24 GiB, 8 CPU)
	@scripts/colima-up.sh
colima-down: ## stop ONLY profile bdl-lab
	@scripts/colima-down.sh
setup: ## .env + colima + doctor
	@scripts/setup.sh
env: ## create .env with random local passwords (mode 600)
	@scripts/gen-env.sh
ensure-network: guard ## create shared network bdl-net if missing (idempotent, safe)
	@scripts/ensure-network.sh
up-core: guard ## safe: create bdl-net + shared volumes only; creates/touches NO container (locked)
	@scripts/lock.sh scripts/ensure-core.sh
up: guard ## start stack (locked, creates bdl-net): make up PROFILES="splunk storage fleet"
	@$(COMPOSE) up -d --remove-orphans
down: guard ## stop stack (keeps volumes)
	@PROFILES="$(ALL_PROFILES)" $(COMPOSE) down
reset: guard ## DESTROY project bdl only (containers, volumes, network); CONFIRM=yes skips prompt
	@scripts/reset.sh
status: ## colima profile, project containers, resources
	@scripts/status.sh
ps: guard ## compose ps
	@PROFILES="$(ALL_PROFILES)" $(COMPOSE) ps
logs: guard ## logs: make logs S=<service>
	@PROFILES="$(ALL_PROFILES)" $(COMPOSE) logs -f --tail=100 $(S)
doctor: ## preflight checks
	@scripts/doctor.sh

-include make/*.mk
