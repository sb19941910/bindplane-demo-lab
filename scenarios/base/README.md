# Scenario base: neutral reference (no overlay)

Status tags: TESTED = verified offline here (`make scenario-check S=base`), NOT-TESTED = needs live Bindplane/containers, UNSUPPORTED = not available in this lab.
All data is synthetic (documentation IP ranges, example.com, fake card numbers). Customer attribute comes from `${CUSTOMER}` in `scenario.env`.

## 1. Customer problem
Teams evaluating Bindplane need a neutral baseline: what does the unmodified gateway pipeline (parse, enrich, redact, reduce) do to a realistic mixed stream before any customer-specific logic is added?

## 2. Demo objective
Show the base pipeline and generators with defaults, and have a before/after anchor for every other scenario. Reduction on Elasticsearch is the base noise filter plus sampling.

## 3. Architecture
```mermaid
flowchart LR
  G1[gen-app] -->|OTLP 4318| GW[gateway bdl-gateway]
  G2[gen-infra] -->|OTLP| GW
  G3[gen-security] -->|syslog 5514/5515| GW
  G4[gen-network] -->|syslog + HTTP 8081| GW
  GW -->|noise filter + sampling| ES[(Elasticsearch)]
```

## 4. Required components
Shared infra: Colima profile bdl-lab, core network, Elasticsearch/Kibana, gateway collector, generator image bdl-gen:1. Scenario adds nothing.

## 5. Telemetry sources
`gen-app`, `gen-infra`, `gen-security`, `gen-network` at EPS 10/10/20/10, seed 42, profile normal (see `docs/demos/pipelines.md`).

## 6. Collector fleet
No scenario fleet overlay. Base fleet (`make fleet-up N=10`) is optional and unchanged.

## 7. Pipeline configuration
`pipeline.overlay.py` on the shared base pipeline `bdl-gateway` (sources OTLP, syslog UDP/TCP, HTTP; parse, enrich, redact, reduce). Offline build: `make scenario-pipeline-check` (TESTED).
Empty overlay: base processors only. Live toggles: `make pipeline-live-reduce-on|off`.

## 8. Destinations
Elasticsearch only (`BDL_DESTINATIONS=elasticsearch`).

## 9. Startup commands
```bash
make colima-up                       # once; profile bdl-lab only
make up   # shared infra (idempotent)
make scenario-use S=base           # SCENARIO into .env, .build/scenario.env, .build/compose.scenario.yml
make scenario-check S=base         # offline validation (no containers)
make gen-build                       # generator image (once)
make scenario-pipeline-check         # offline build of bdl-gateway with this overlay
make elastic-up elastic-apply   # shared Elasticsearch destination (once)
make scenario-pipeline-apply       # bindplane apply + rollout of bdl-gateway (needs Bindplane profile and destinations applied)
make scenario-up                     # base gen-* with scenario EPS/SEED + scenario gen-* services
```

## 10. Demo walkthrough
1. `make scenario-use S=base`, `make scenario-up`.
2. `make pipeline-live-reduce-off` then `make pipeline-measure SECS=60`: full stream baseline.
3. `make pipeline-live-reduce-on` and measure again: reduction from noise filter and sampling.
4. Switch to any other scenario to show the overlay delta on the same generators.

## 11. Expected results
Reduction ratio as in `docs/demos/pipelines.md` (NOT-TESTED here against a live collector; offline build TESTED).

## 12. Cleanup commands
```bash
make scenario-down     # removes ONLY this scenario's own gen-* containers
make scenario-clean    # + deletes generated .build/scenario.*, .build/compose.scenario.yml, resets SCENARIO=base
make gen-up            # optional: recreate base generators with .env defaults (they keep scenario EPS until recreated)
make fleet-down        # only if you started the fleet for this scenario
```
Shared infrastructure (Colima, Elasticsearch, Splunk, SeaweedFS, Bindplane resources of other scenarios) is never stopped or deleted by these targets. No global `make down`/`make reset` is needed.
