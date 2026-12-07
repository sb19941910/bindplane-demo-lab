# Destination targets (owner: destination-engineer). Included by the main Makefile.
export PATH := $(HOME)/.local/bin:$(PATH)
DEST_CTX    ?= colima-bdl-lab
DEST_DC     = docker --context $(DEST_CTX) compose --env-file .env -p bdl
DEST_SCRIPT = infrastructure/destinations/scripts

define dest_guard
@docker context inspect $(DEST_CTX) >/dev/null 2>&1 || { echo "docker context $(DEST_CTX) missing: run make colima-up"; exit 1; }
@docker --context $(DEST_CTX) network inspect bdl-net >/dev/null 2>&1 || { echo "network bdl-net missing: run make up (core) first"; exit 1; }
endef

.PHONY: elastic-up elastic-down elastic-verify elastic-apply splunk-up splunk-down splunk-verify splunk-apply dt-apply dt-verify dt-down dest-render
elastic-up:
	$(dest_guard)
	$(DEST_DC) -f infrastructure/compose/elastic.yml up -d --no-recreate --wait elasticsearch kibana
	$(DEST_DC) -f infrastructure/compose/elastic.yml run --rm kibana-setup
elastic-down:
	$(DEST_DC) -f infrastructure/compose/elastic.yml rm -sf kibana-setup kibana elastic-setup elasticsearch   # volumes kept; `make reset` wipes. Never `down --remove-orphans`: shared project bdl
elastic-verify:
	$(DEST_SCRIPT)/elastic-verify.sh $(ARGS)
elastic-apply:
	$(DEST_SCRIPT)/dest-apply.sh elasticsearch

splunk-up:
	$(dest_guard)
	@grep -q '^SPLUNK_PLATFORM=linux/amd64' .env || { echo "SPLUNK_PLATFORM=linux/amd64 must be set in .env (explicit opt-in to unsupported emulation)"; exit 1; }
	@echo "NOTE: Splunk amd64 runs EMULATED on arm64 (not vendor supported); 4 GB limit; Free licence after trial."
	$(DEST_DC) -f infrastructure/compose/splunk.yml --profile splunk up -d --wait splunk
	$(DEST_SCRIPT)/splunk-setup.sh
splunk-down:
	$(DEST_DC) -f infrastructure/compose/splunk.yml --profile splunk rm -sf splunk   # not `down --remove-orphans`: would remove other modules' containers (project bdl)
splunk-verify:
	$(DEST_SCRIPT)/splunk-verify.sh $(ARGS)
splunk-apply:
	$(DEST_SCRIPT)/dest-apply.sh splunk

# Dynatrace: no local container (SaaS). dt-* only apply the Bindplane destination and query the tenant.
dt-apply:
	$(DEST_SCRIPT)/dest-apply.sh dynatrace
dt-verify:
	$(DEST_SCRIPT)/dt-verify.sh $(ARGS)
dt-down:
	@echo "nothing to stop: Dynatrace is SaaS. Remove destination with: bindplane delete destination bdl-dest-dynatrace"
dest-render:
	$(DEST_SCRIPT)/dest-apply.sh all --dry-run
