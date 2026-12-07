# Fleet management targets (owner: fleet-management-engineer). Included by the main Makefile (-include make/*.mk).
# Logic lives in infrastructure/collectors/fleet.sh. Touches only compose services fleet-*/fleet-loggen and
# Bindplane resources bdl-fleet-* / bdl-dest-fleet-*. Never runs a global compose down.
export PATH := $(HOME)/.local/bin:$(PATH)
FLEET_SH := infrastructure/collectors/fleet.sh
N ?= 10
COLLECTORS ?= $(N)
GROUP ?= production
VARIANT ?= v2
TARGET ?= fleet-1
ROLLOUT_FLAGS ?=
export FLEET_SIZE := $(N)

.PHONY: fleet-gen fleet-apply fleet-up fleet-status fleet-scale fleet-failure fleet-recover fleet-down fleet-rollout fleet-rollback fleet-history fleet-break fleet-heal fleet-prune demo-fleet

fleet-gen: ## regenerate infrastructure/collectors/fleet.yml (20 services max)
	@python3 infrastructure/collectors/gen-fleet.py && echo "fleet.yml regenerated"
fleet-apply: ## apply bdl-dest-fleet-otlp + 5 bdl-fleet-<group> configs to Bindplane and start first rollouts
	@$(FLEET_SH) apply
fleet-up: ## start N fleet collectors (default 10) + log generator: make fleet-up N=5
	@$(FLEET_SH) up $(N)
fleet-status: ## containers, memory, Bindplane collectors/rollouts (bdl-fleet only)
	@$(FLEET_SH) status
fleet-scale: ## resize to COLLECTORS=<1..20>: make fleet-scale COLLECTORS=10
	@$(FLEET_SH) scale $(COLLECTORS)
fleet-failure: ## stop TARGET=fleet-<n>[,..] or a whole group (TARGET=remote)
	@$(FLEET_SH) stop-svc $(TARGET)
fleet-recover: ## start TARGET again (same identity: volume keeps manager.yaml)
	@$(FLEET_SH) start-svc $(TARGET)
fleet-down: ## stop+remove all fleet containers (volumes/identity kept)
	@$(FLEET_SH) down
fleet-rollout: ## apply variant + start rollout: make fleet-rollout GROUP=production VARIANT=v2 [ROLLOUT_FLAGS="--initial 1 --multiplier 2 --max-errors 1"]
	@$(FLEET_SH) rollout $(GROUP) $(VARIANT) $(ROLLOUT_FLAGS)
fleet-rollback: ## re-apply known-good base YAML as a new version + rollout: make fleet-rollback GROUP=production
	@$(FLEET_SH) rollback $(GROUP)
fleet-history: ## config versions: make fleet-history GROUP=production
	@$(FLEET_SH) history $(GROUP)
fleet-break: ## roll out a deliberately invalid config to GROUP=development (rollout shows errors)
	@$(FLEET_SH) rollout development broken $(ROLLOUT_FLAGS)
fleet-heal: ## roll the good development config back out (recovery from fleet-break)
	@$(FLEET_SH) rollback development
fleet-prune: ## CONFIRM=yes: delete DISCONNECTED bdl-fleet collectors from Bindplane
	@$(FLEET_SH) prune

demo-fleet: ## guided walkthrough of demos 1-8 (DEMO_AUTO=1 to skip pauses)
	@DEMO_AUTO=$(DEMO_AUTO) infrastructure/collectors/demo-fleet.sh
