# Scenario overlay targets. Owner: customer-scenario-engineer. Included by the Makefile (-include make/*.mk).
# Logic: scenarios/_tools/scenario.py. Touches only: .env SCENARIO line, .build/scenario.*, .build/compose.scenario.yml,
# .build/scenarios/, and compose services defined by the active scenario (gen-<scenario>-*). Never a global down/reset.
SCN := python3 scenarios/_tools/scenario.py
SCN_ENV := set -a; [ -f .build/scenario.env ] && . .build/scenario.env; set +a
.PHONY: scenario-list scenario-use scenario-check scenario-check-all scenario-status scenario-up scenario-down scenario-clean \
        scenario-pipeline-check scenario-pipeline-apply

scenario-list: ## list scenarios (* = active)
	@$(SCN) list
scenario-use: ## activate scenario: make scenario-use S=manufacturing (writes .env SCENARIO + .build/scenario.env + .build/compose.scenario.yml)
	@test -n "$(S)" || { echo "usage: make scenario-use S=<name> (see make scenario-list)"; exit 1; }
	@$(SCN) use $(S)
scenario-check: ## offline validation of S=<name>: compose config, pipeline build, README sections (no containers)
	@test -n "$(S)" || { echo "usage: make scenario-check S=<name|all>"; exit 1; }
	@$(SCN) check $(S)
scenario-check-all: ## offline validation of every scenario
	@$(SCN) check all
scenario-status: guard ## active scenario and its own containers
	@echo "active: $$($(SCN) current)"; svcs="$$($(SCN) services)"; if [ -n "$$svcs" ]; then $(COMPOSE) ps $$svcs; else echo "no scenario-specific services"; fi
scenario-up: guard ## start the active scenario generators (base gen-* with scenario EPS/SEED + scenario gen-<name>-*); needs gateway/up first
	@test -f .build/compose.scenario.yml || { echo "no active scenario: make scenario-use S=<name>"; exit 1; }
	@mkdir -p .build/control
	@$(SCN_ENV); PROFILES="scenario" $(COMPOSE) up -d --no-deps gen-app gen-infra gen-security gen-network $$($(SCN) services)
scenario-down: guard ## stop+remove ONLY scenario-specific gen-<name>-* containers (base gen-* and everything else untouched)
	@svcs="$$($(SCN) services)"; if [ -n "$$svcs" ]; then PROFILES="scenario" $(COMPOSE) rm -sf $$svcs; else echo "no scenario-specific services"; fi
scenario-clean: ## remove scenario containers (gen-<name>-*), generated files, reset SCENARIO=base; base gen-* keep running until make gen-up
	@if docker context inspect $(DOCKER_CONTEXT) >/dev/null 2>&1 && [ "$$(docker info --format '{{.Name}}' 2>/dev/null)" = "colima-bdl-lab" ]; then \
	  svcs="$$($(SCN) services)"; [ -z "$$svcs" ] || PROFILES="scenario" $(COMPOSE) rm -sf $$svcs; \
	else echo "(colima-bdl-lab not running: skipping container removal)"; fi
	@$(SCN) clean
scenario-pipeline-check: ## build bdl-gateway with the active scenario overlay (offline), output .build/scenarios/<name>/
	@test -f .build/scenario.env || { echo "no active scenario"; exit 1; }
	@$(SCN_ENV); mkdir -p .build/scenarios/$$SCENARIO; python3 configurations/pipelines/pipeline.py check --overlay .build/scenario.overlay.py --out .build/scenarios/$$SCENARIO/bdl-gateway.yaml
scenario-pipeline-apply: ## bindplane apply bdl-gateway + rollout with the scenario overlay and destinations (needs Bindplane + destinations)
	@test -f .build/scenario.env || { echo "no active scenario"; exit 1; }
	@$(SCN_ENV); python3 configurations/pipelines/pipeline.py apply --rollout --overlay .build/scenario.overlay.py
