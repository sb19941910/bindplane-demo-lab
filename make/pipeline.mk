# Pipeline + generator targets. Owner: pipeline-engineer. Included by the Makefile (-include make/*.mk).
PIPE := python3 configurations/pipelines/pipeline.py
CONTROL_DIR := .build/control
GEN_SERVICES := gen-app gen-infra gen-security gen-network
SECS ?= 60
P ?= normal
R ?= 0.50
.PHONY: pipeline-check pipeline-build pipeline-apply pipeline-status pipeline-measure \
        pipeline-live-reduce-on pipeline-live-reduce-off pipeline-live-drop-debug pipeline-live-keep-debug pipeline-live-sample pipeline-live-undo \
        gen-build gen-up gen-down gen-status gen-logs gen-stats gen-profile \
        fault-app-failure fault-infra-incident fault-security-incident fault-high-volume fault-bruteforce fault-portscan fault-auditclear fault-off

pipeline-check: ## build bdl-gateway offline + safety checks (no network)
	@$(PIPE) check
pipeline-build: ## write .build/pipelines/bdl-gateway.yaml (mode 600); DESTS=elasticsearch,s3,...
	@$(PIPE) build $(if $(DESTS),--destinations $(DESTS))
pipeline-apply: ## bindplane apply bdl-gateway + rollout; DESTS=elasticsearch,s3 OVERLAY=file
	@$(PIPE) apply --rollout $(if $(DESTS),--destinations $(DESTS)) $(if $(OVERLAY),--overlay $(OVERLAY))
pipeline-status: ## bdl-gateway config + rollout status
	@$(PIPE) status
pipeline-live-reduce-on: ## LIVE: enable noise filter + sampling on Elasticsearch, apply+rollout
	@$(PIPE) live reduce-on
pipeline-live-reduce-off: ## LIVE: send the full stream to Elasticsearch (baseline)
	@$(PIPE) live reduce-off
pipeline-live-drop-debug: ## LIVE: drop DEBUG on Elasticsearch
	@$(PIPE) live drop-debug-on
pipeline-live-keep-debug: ## LIVE: undo drop-debug
	@$(PIPE) live drop-debug-off
pipeline-live-sample: ## LIVE: sampling drop ratio, R=0.50
	@$(PIPE) live sample=$(R)
pipeline-live-undo: ## LIVE: reset all live toggles to defaults
	@$(PIPE) live undo
pipeline-measure: guard ## measure input/output events+bytes and reduction over SECS=60
	@docker run --rm --network bdl-net -e ELASTIC_PASSWORD="$$(grep '^ELASTIC_PASSWORD=' .env | cut -d= -f2-)" bdl-gen:1 python /measure.py run $(SECS)

gen-build: guard ## build generator image (once, via gen-app)
	@$(COMPOSE) build gen-app
gen-up: guard ## start generators (EPS_APP/INFRA/SECURITY/NETWORK, GEN_PROFILE from .env)
	@mkdir -p $(CONTROL_DIR)
	@$(COMPOSE) build gen-app
	@$(COMPOSE) up -d $(GEN_SERVICES)
gen-down: guard ## stop and remove generator containers only
	@$(COMPOSE) down $(GEN_SERVICES)
gen-status: guard ## generator containers
	@$(COMPOSE) ps $(GEN_SERVICES)
gen-logs: guard ## generator logs, S=gen-app optional
	@$(COMPOSE) logs --tail=30 $(or $(S),$(GEN_SERVICES))
gen-stats: guard ## live counters of each generator (events, bytes, profile)
	@for s in app infra security network; do printf "gen-%s " $$s; $(COMPOSE) exec -T gen-$$s python -c "import urllib.request;print(urllib.request.urlopen('http://127.0.0.1:9100/').read().decode())"; done
gen-profile: ## live profile switch: make gen-profile P=normal|high|app-failure|infra-incident|security-incident|high-volume
	@mkdir -p $(CONTROL_DIR) && printf '{"profile":"$(P)"}\n' > $(CONTROL_DIR)/faults.tmp && mv $(CONTROL_DIR)/faults.tmp $(CONTROL_DIR)/faults.json && echo "profile -> $(P)"

fault-app-failure: ## FAULT: checkout/payment errors + latency
	@$(MAKE) --no-print-directory gen-profile P=app-failure
fault-infra-incident: ## FAULT: node-02/03 CPU/mem/disk saturation, OOM, link flaps
	@$(MAKE) --no-print-directory gen-profile P=infra-incident
fault-security-incident: ## FAULT: brute force + port scan + audit log clear
	@$(MAKE) --no-print-directory gen-profile P=security-incident
fault-high-volume: ## FAULT: 10x volume + DEBUG flood
	@$(MAKE) --no-print-directory gen-profile P=high-volume
fault-bruteforce: ## FAULT only: ssh brute force
	@mkdir -p $(CONTROL_DIR) && printf '{"faults":["bruteforce"]}\n' > $(CONTROL_DIR)/faults.json && echo "fault bruteforce on"
fault-portscan: ## FAULT only: port scan
	@mkdir -p $(CONTROL_DIR) && printf '{"faults":["portscan"]}\n' > $(CONTROL_DIR)/faults.json && echo "fault portscan on"
fault-auditclear: ## FAULT only: audit log cleared + suid chmod
	@mkdir -p $(CONTROL_DIR) && printf '{"faults":["auditclear"]}\n' > $(CONTROL_DIR)/faults.json && echo "fault auditclear on"
fault-off: ## clear faults, back to profile normal
	@$(MAKE) --no-print-directory gen-profile P=normal
