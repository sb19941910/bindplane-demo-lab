# Scenario enterprise-it: multiple environments, different configs, multiple destinations, governance

Status tags: TESTED = verified offline here (`make scenario-check S=enterprise-it`), NOT-TESTED = needs live Bindplane/containers, UNSUPPORTED = not available in this lab.
All data is synthetic (documentation IP ranges, example.com, fake card numbers). Customer attribute comes from `${CUSTOMER}` in `scenario.env`.

## 1. Customer problem
A central IT organisation runs dev, test and prod with different needs: prod goes to several tools, dev must not create cost, security data has an owner and a retention rule, and auditors ask who changed which pipeline and when. Today each team copies configs and drifts.

## 2. Demo objective
Show one platform, many configurations: environment-specific fleet groups, per-destination routing rules, governance attributes (owner, classification, retention, cost center) and safe rollout/rollback of config changes.

## 3. Architecture
```mermaid
flowchart LR
  DEV[dev collectors env=dev] --> GW
  PROD[prod collectors env=prod] --> GW
  SEC[secops collectors] --> GW
  GW[gateway + enterprise-it governance overlay] -->|app + infra| DT[(Dynatrace)]
  GW -->|security| SP[(Splunk)]
  GW -->|ops search, no dev/test INFO| ES[(Elasticsearch)]
  GW -->|retention-class tagged| S3[(S3 archive)]
  BP[Bindplane versions + rollouts + rollback] -. governs .-> GW
```

## 4. Required components
Shared: gateway, Elasticsearch, Splunk (profile splunk), SeaweedFS (profile storage), Dynatrace (optional), Bindplane SaaS and fleet collectors. Scenario: `gen-eit-dev`, `gen-eit-prod`.

## 5. Telemetry sources
| Source | Generator | Environment |
|---|---|---|
| application services | `gen-eit-prod`, `gen-app` | prod |
| application services (noisy) | `gen-eit-dev` | dev/test (host numbers 05/06 mark test/dev in infra data) |
| infrastructure | `gen-infra` | prod/test/dev by host |
| security | `gen-security` | owner team-secops, confidential |
| network | `gen-network` | owner team-network |

## 6. Collector fleet
Fleet overlay `fleet.overlay.yml`: `bdl-eit-<prod|dev|secops|shared|branch>-<n>` with `env` label (development group = dev, others prod). Different configs per group already exist as `bdl-fleet-<group>`; demonstrate a change on `development` only (`make fleet-rollout GROUP=development VARIANT=broken` via `make fleet-break`, recovery `make fleet-heal`). NOT-TESTED live.

## 7. Pipeline configuration
`pipeline.overlay.py` on the shared base pipeline `bdl-gateway` (sources OTLP, syslog UDP/TCP, HTTP; parse, enrich, redact, reduce). Offline build: `make scenario-pipeline-check` (TESTED).
- `post-parse` `eit-env`: `environment`, `data.owner`, `data.classification`, `cost.center`.
- `pre-route` `eit-retention`: `retention.class` (7d dev, 30d default, 365d confidential).
- `dest:elasticsearch`: no INFO/DEBUG from dev and test.
- `dest:s3`: `archive.reason=compliance-<retention.class>`.
- `dest:dynatrace`: `dt.security_context` = data owner.
- routes: OTLP to Dynatrace, S3, Elasticsearch; CEF to Splunk and S3; auth to Splunk, S3, Elasticsearch; HTTP to Elasticsearch and S3.

## 8. Destinations
All four: `bdl-dest-elasticsearch`, `bdl-dest-splunk`, `bdl-dest-dynatrace`, `bdl-dest-s3`. Overlay shows destination-specific governance on one shared pipeline.

## 9. Startup commands
```bash
make colima-up                       # once; profile bdl-lab only
make up PROFILES="splunk storage"   # shared infra (idempotent)
make scenario-use S=enterprise-it           # SCENARIO into .env, .build/scenario.env, .build/compose.scenario.yml
make scenario-check S=enterprise-it         # offline validation (no containers)
make gen-build                       # generator image (once)
make scenario-pipeline-check         # offline build of bdl-gateway with this overlay
make elastic-up elastic-apply splunk-up splunk-apply s3-up archive-apply dt-apply
make scenario-pipeline-apply       # bindplane apply + rollout of bdl-gateway (needs Bindplane profile and destinations applied)
make scenario-up                     # base gen-* with scenario EPS/SEED + scenario gen-* services
```

## 10. Demo walkthrough
1. `make fleet-up N=10`; show fleet by `env` label.
2. `make scenario-up`; show attributes `environment`, `data.owner`, `retention.class` on a record.
3. Per-destination view: Splunk has only secops data, Elasticsearch has no dev INFO, S3 holds everything with retention tags.
4. Governance: `make fleet-break` rolls an invalid config to the dev group only; rollout shows errors; `make fleet-heal` recovers; `make fleet-history GROUP=development` is the audit trail.
5. `make pipeline-live-reduce-off` / `on` to show an operator-controlled change with a new version.

## 11. Expected results
- Three destinations hold different subsets of the same stream (live NOT-TESTED; routes and filters verified in the built config offline).
- Broken config affects only the dev group; rollback restores it (mechanism documented in `docs/demos/fleet-management.md`).
- Version history per group as audit evidence.

## 12. Cleanup commands
```bash
make scenario-down     # removes ONLY this scenario's own gen-* containers
make scenario-clean    # + deletes generated .build/scenario.*, .build/compose.scenario.yml, resets SCENARIO=base
make gen-up            # optional: recreate base generators with .env defaults (they keep scenario EPS until recreated)
make fleet-down        # only if you started the fleet for this scenario
```
Shared infrastructure (Colima, Elasticsearch, Splunk, SeaweedFS, Bindplane resources of other scenarios) is never stopped or deleted by these targets. No global `make down`/`make reset` is needed.
