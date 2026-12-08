# Fleet + Gateway management targets (owner: fleet-management-engineer). Model: 5 Bindplane Edge Fleets (kind Fleet, joined by label
# fleet=bdl-fleet-<group>) and the Bindplane Gateway bdl-gateway (gateway-1/2 behind load balancer `gateway`). Included by the main Makefile (-include make/*.mk).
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

.PHONY: fleet-migrate gateway-stop gateway-start gateway-status fleet-move fleet-unfleet fleet-unapply fleet-gen fleet-apply fleet-up fleet-status fleet-scale fleet-failure fleet-recover fleet-down fleet-rollout fleet-rollback fleet-history fleet-break fleet-heal fleet-prune demo-fleet

fleet-gen: ## regenerate infrastructure/collectors/fleet.yml (20 services max)
	@python3 infrastructure/collectors/gen-fleet.py && echo "fleet.yml regenerated"
fleet-apply: ## apply bdl-dest-fleet-otlp, 5 configs (+rollout), then the 5 Edge Fleet resources bdl-fleet-<group>
	@$(FLEET_SH) apply
fleet-up: ## start N fleet collectors (default 10) + log generator: make fleet-up N=5
	@$(FLEET_SH) up $(N)
fleet-status: ## containers, memory, Edge Fleets + members, collectors, rollouts (bdl-fleet only)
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
gateway-status: ## Bindplane Gateway bdl-gateway: containers, members, load balancer log
	@$(FLEET_SH) gateway-status
gateway-stop: ## stop ONE gateway collector, LB keeps serving: make gateway-stop TARGET=gateway-1
	@$(FLEET_SH) gateway-stop $(if $(filter fleet-1,$(TARGET)),gateway-1,$(TARGET))
gateway-start: ## start it again: make gateway-start TARGET=gateway-1
	@$(FLEET_SH) gateway-start $(if $(filter fleet-1,$(TARGET)),gateway-1,$(TARGET))
fleet-move: ## move ONE collector to another Edge Fleet: make fleet-move TARGET=fleet-2 GROUP=security
	@$(FLEET_SH) move $(TARGET) $(GROUP)
fleet-migrate: ## one-off: relabel existing bdl-fleet-* collectors (drop configuration=, set fleet=) after an upgrade
	@$(FLEET_SH) migrate
fleet-unfleet: ## remove collector TARGET=fleet-<n> from its fleet (falls back to own configuration label/empty config)
	@$(FLEET_SH) unfleet $(TARGET)
fleet-unapply: ## CONFIRM=yes: delete the 5 EMPTY bdl-fleet-* Fleet resources
	@$(FLEET_SH) unapply
fleet-prune: ## CONFIRM=yes: delete DISCONNECTED bdl-fleet collectors from Bindplane
	@$(FLEET_SH) prune

demo-fleet: ## guided walkthrough of demos 1-8 (DEMO_AUTO=1 to skip pauses)
	@DEMO_AUTO=$(DEMO_AUTO) infrastructure/collectors/demo-fleet.sh
