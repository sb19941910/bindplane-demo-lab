# Storage / archive / rehydration targets (owner: storage-rehydration-engineer).
export PATH := $(HOME)/.local/bin:$(PATH)
S3_DC = scripts/lock.sh docker --context colima-bdl-lab compose --env-file .env -p bdl -f infrastructure/compose/core.yml -f infrastructure/compose/storage.yml --profile storage
.PHONY: archive-standalone s3-up s3-down s3-inspect archive-apply archive-status rehydrate-apply rehydrate-standalone rehydrate-up rehydrate-down demo-archive demo-rehydrate
s3-up: ## start SeaweedFS (service s3) and create bucket
	$(S3_DC) up -d --wait s3
	$(S3_DC) run --rm s3-setup
s3-down: ## stop ONLY the s3 service (volume kept)
	$(S3_DC) stop s3 && $(S3_DC) rm -f s3 s3-setup
s3-inspect: ## list archive bucket + validate newest object as OTLP JSON (PREFIX=prefix)
	@infrastructure/storage/s3-inspect.sh $(PREFIX)
archive-apply: ## render+apply Bindplane destination bdl-dest-s3 (needs bindplane profile)
	@infrastructure/storage/archive-apply.sh $(ARGS)
archive-status: s3-inspect ## alias of s3-inspect
rehydrate-apply: ## apply config bdl-rehydrate: make rehydrate-apply START=2026-12-07T13:00 END=2026-12-07T14:00 [DEST=bdl-dest-elasticsearch]
	@infrastructure/storage/rehydrate-apply.sh "$(START)" "$(END)" $(DEST) $(ARGS)
rehydrate-standalone: ## native receiver without OpAMP, checkpointed, terminates: START= END= [RH_PREFIX=] [FORCE=1 replays]
	@infrastructure/storage/rehydrate-standalone.sh "$(START)" "$(END)"
rehydrate-up: ## start the `rehydrator` collector (needs OpAMP vars in .env)
	$(S3_DC) --profile rehydrate up -d rehydrator
rehydrate-down: ## stop ONLY the rehydrator
	$(S3_DC) --profile rehydrate stop rehydrator && $(S3_DC) --profile rehydrate rm -f rehydrator
demo-archive: s3-up archive-apply ## storage + archive destination; then attach bdl-dest-s3 to a pipeline and inspect
	@echo "Next: add destination bdl-dest-s3 to bdl-gateway (pipeline-engineer), generate data, then: make s3-inspect"
demo-rehydrate: ## native rehydrate (OpAMP): START= END= [DEST=]; falls back to hint if no OpAMP key
	@[ -n "$$(grep -E '^BINDPLANE_OPAMP_ENDPOINT=.+' .env)" ] || { echo "NOT-TESTED path: BINDPLANE_OPAMP_ENDPOINT/BINDPLANE_SECRET_KEY empty in .env. Use 'make rehydrate-standalone START= END=' (tested, no OpAMP)."; exit 1; }
	$(MAKE) rehydrate-apply START=$(START) END=$(END) DEST=$(DEST)
	$(MAKE) rehydrate-up
archive-standalone: ## write sample records to the archive prefix without OpAMP (standalone writer): [N=3]
	@infrastructure/storage/archive-standalone.sh $(or $(N),3)
