# Scenario retail: multi-store, regional collectors, fleet expansion

Status tags: TESTED = verified offline here (`make scenario-check S=retail`), NOT-TESTED = needs live Bindplane/containers, UNSUPPORTED = not available in this lab.
All data is synthetic (documentation IP ranges, example.com, fake card numbers). Customer attribute comes from `${CUSTOMER}` in `scenario.env`.

## 1. Customer problem
A retailer opens stores continuously. Each store needs a collector, regions need their own aggregation and masking rules, and onboarding the 50th store must not mean 50 hand-built configs. Point-of-sale logs contain loyalty ids and card data, and logistics chatter inflates the search cluster.

## 2. Demo objective
Show fleet expansion (5 to 10 to 20 collectors) with labels per region and store, central pipeline changes that reach every store through rollouts, loyalty-id masking, and channel-aware reduction on Elasticsearch.

## 3. Architecture
```mermaid
flowchart LR
  subgraph EMEA
    S1[store collectors] --> R1[regional view: region=emea]
  end
  subgraph AMER
    S2[store collectors] --> R2[region=amer]
  end
  subgraph APAC
    S3[store collectors] --> R3[region=apac]
  end
  R1 --> GW[gateway + retail overlay]
  R2 --> GW
  R3 --> GW
  GW -->|pos + ecommerce| DT[(Dynatrace)]
  GW -->|reduced: no routine logistics| ES[(Elasticsearch)]
  BP[Bindplane fleet and rollouts] -. OpAMP .-> S1
  BP -. OpAMP .-> S2
  BP -. OpAMP .-> S3
```

## 4. Required components
Shared: gateway, Elasticsearch, Bindplane SaaS, fleet collectors (`make fleet-up`, `fleet-scale`). Optional Dynatrace destination. Scenario: `gen-rt-pos-emea`, `gen-rt-pos-amer` (extra POS/e-commerce load).

## 5. Telemetry sources
| Source | Generator | Notes |
|---|---|---|
| POS and e-commerce services | `gen-app`, `gen-rt-pos-emea`, `gen-rt-pos-amer` | OTLP logs, traces, metrics; emails and card numbers present for redaction |
| store infrastructure | `gen-infra` | OTLP host/container logs and metrics |
| store firewalls | `gen-security` | syslog CEF |
| store network | `gen-network` | syslog and SNMP-poll JSON |
| store log lines (fleet) | `fleet-loggen` | syslog UDP to each fleet collector (PII, DEBUG noise) |

## 6. Collector fleet
Fleet overlay `fleet.overlay.yml` names collectors `bdl-retail-<region>-store-<nn>` with labels `region`, `store`, `industry=retail` (regions rotate emea, amer, apac).
Expansion demo: `make fleet-up N=5`, then `make fleet-scale COLLECTORS=10`, then `COLLECTORS=20` (resource limit 0.25 CPU, 256 MB each; check `make status`).
Group configs for production/remote (WARN-only, redaction) stay the shared base ones. NOT-TESTED live (needs OpAMP vars in `.env`).

## 7. Pipeline configuration
`pipeline.overlay.py` on the shared base pipeline `bdl-gateway` (sources OTLP, syslog UDP/TCP, HTTP; parse, enrich, redact, reduce). Offline build: `make scenario-pipeline-check` (TESTED).
- `post-parse` `rt-store`: `retail.region`, `retail.channel` (pos, ecommerce, logistics, store-it).
- `pre-route` `rt-mask`: masks loyalty ids `LC-########` in attributes and body (on top of base email/card redaction).
- `dest:elasticsearch` `rt-es-drop-logistics`: routine logistics logs below WARN are not indexed in Elasticsearch.
- routes: base defaults (OTLP to Dynatrace and Elasticsearch, syslog/HTTP to Elasticsearch).

## 8. Destinations
`bdl-dest-elasticsearch` and `bdl-dest-dynatrace`.

## 9. Startup commands
```bash
make colima-up                       # once; profile bdl-lab only
make up   # shared infra (idempotent)
make scenario-use S=retail           # SCENARIO into .env, .build/scenario.env, .build/compose.scenario.yml
make scenario-check S=retail         # offline validation (no containers)
make gen-build                       # generator image (once)
make scenario-pipeline-check         # offline build of bdl-gateway with this overlay
make elastic-up elastic-apply dt-apply
make scenario-pipeline-apply       # bindplane apply + rollout of bdl-gateway (needs Bindplane profile and destinations applied)
make scenario-up                     # base gen-* with scenario EPS/SEED + scenario gen-* services
```

## 10. Demo walkthrough
1. `make fleet-up N=5`, show 5 collectors with region/store labels in Bindplane.
2. `make fleet-scale COLLECTORS=10`: expansion without new config; then `COLLECTORS=20` if resources allow.
3. `make scenario-up`; DQL: `fetch logs | filter bdl.scenario == "retail" | summarize count(), by:{retail.region, retail.channel}`.
4. Show masking: search `LC-` in Elasticsearch, only `LC-********` appears.
5. `make fault-app-failure`: checkout/payment errors per channel.
6. Take a region offline: `make fleet-failure TARGET=fleet-3`, then `make fleet-recover TARGET=fleet-3`.

## 11. Expected results
- Fleet grows without new configuration objects (NOT-TESTED live).
- No raw loyalty ids or card numbers in either destination (rule TESTED offline as built OTTL; live NOT-TESTED).
- Elasticsearch index smaller than Dynatrace (logistics + noise dropped).

## 12. Cleanup commands
```bash
make scenario-down     # removes ONLY this scenario's own gen-* containers
make scenario-clean    # + deletes generated .build/scenario.*, .build/compose.scenario.yml, resets SCENARIO=base
make gen-up            # optional: recreate base generators with .env defaults (they keep scenario EPS until recreated)
make fleet-down        # only if you started the fleet for this scenario
```
Shared infrastructure (Colima, Elasticsearch, Splunk, SeaweedFS, Bindplane resources of other scenarios) is never stopped or deleted by these targets. No global `make down`/`make reset` is needed.
