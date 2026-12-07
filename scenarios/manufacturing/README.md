# Scenario manufacturing: multi-factory fleet, industrial telemetry, Dynatrace

Status tags: TESTED = verified offline here (`make scenario-check S=manufacturing`), NOT-TESTED = needs live Bindplane/containers, UNSUPPORTED = not available in this lab.
All data is synthetic (documentation IP ranges, example.com, fake card numbers). Customer attribute comes from `${CUSTOMER}` in `scenario.env`.

## 1. Customer problem
A manufacturer runs three plants with line controllers, switches and MES services. OT network and device telemetry is noisy, arrives in different formats and sits in plant silos; operations cannot see a line stoppage together with the network and MES symptoms, and every plant maintains its own collector configuration.

## 2. Demo objective
Show one managed fleet (collectors per plant, one config per group) feeding an enriched, plant-tagged stream into Dynatrace for operations while a search copy stays in Elasticsearch, and show how a network fault on one line becomes visible with plant and line context.

## 3. Architecture
```mermaid
flowchart LR
  subgraph Vienna
    A1[line-a switches] --> C1[fleet collector vienna]
  end
  subgraph Graz
    A2[line-b switches] --> C2[fleet collector graz]
  end
  subgraph Linz
    A3[edge hosts + MES] --> C3[fleet collector linz]
  end
  C1 --> GW[gateway bdl-gateway + manufacturing overlay]
  C2 --> GW
  C3 --> GW
  GW -->|plant, line, ot.zone, ot.alarm, dt.security_context| DT[(Dynatrace)]
  GW --> ES[(Elasticsearch search copy)]
```

## 4. Required components
Shared: gateway, Elasticsearch, Bindplane (SaaS). Optional: fleet collectors (`make fleet-up N=10`), Dynatrace destination (`make dt-apply`, needs DT tokens in `.env`, never printed). Scenario: generators `gen-mfg-line-a`, `gen-mfg-line-b` (network), `gen-mfg-edge` (infra).

## 5. Telemetry sources
| Source | Generator | Transport | Industrial reading |
|---|---|---|---|
| line-a / line-b network devices | `gen-mfg-line-a/b`, `gen-network` | syslog TCP 5515, SNMP-poll JSON HTTP 8081 | switch ports, link flaps, device CPU of line switches |
| edge hosts | `gen-mfg-edge`, `gen-infra` | OTLP | industrial PCs / edge nodes, container and kernel logs |
| MES services | `gen-app` | OTLP | order, cart, payment services stand in for MES transactions |
| DMZ firewall | `gen-security` | syslog UDP 5514 CEF | IT/OT boundary |

UNSUPPORTED in the generator: real OPC UA / Modbus / MQTT. The story uses the SNMP-poll and syslog streams as OT proxies (NOT-TESTED with real PLCs). Bindplane has OPC-UA-capable receivers only via the contrib distribution, not exercised here.

## 6. Collector fleet
Fleet overlay `fleet.overlay.yml` renames fleet-1..20 to plants (vienna, graz, linz, rotating) and adds `site=` and `industry=manufacturing` labels while keeping `configuration=bdl-fleet-<group>`.
`FLEET_SIZE=10` in `fleet.env`: `make fleet-up N=10` gives about three collectors per plant across five groups. Rollout/rollback of a group config: `make fleet-rollout GROUP=production VARIANT=v2`, `make fleet-rollback GROUP=production` (see `docs/demos/fleet-management.md`). Needs `BINDPLANE_OPAMP_ENDPOINT` and `BINDPLANE_SECRET_KEY` in `.env` (NOT-TESTED live).

## 7. Pipeline configuration
`pipeline.overlay.py` on the shared base pipeline `bdl-gateway` (sources OTLP, syslog UDP/TCP, HTTP; parse, enrich, redact, reduce). Offline build: `make scenario-pipeline-check` (TESTED).
- `post-parse` `mfg-plant`: `plant`, `production.line`, `ot.zone`, `ot.system` from host name / source.
- `pre-route` `mfg-alarm`: `ot.alarm` for WARN+, `asset.criticality` for supervisory-level alarms.
- `dest:dynatrace` `mfg-dt-context`: `dt.security_context` = plant (per-plant access in Dynatrace).
- routes: SNMP-poll HTTP and network syslog to Dynatrace and Elasticsearch, firewall CEF to Elasticsearch only.

## 8. Destinations
`bdl-dest-dynatrace` (logs, metrics; cumulative-to-delta in base) and `bdl-dest-elasticsearch` (search copy, base reduction applies).

## 9. Startup commands
```bash
make colima-up                       # once; profile bdl-lab only
make up   # shared infra (idempotent)
make scenario-use S=manufacturing           # SCENARIO into .env, .build/scenario.env, .build/compose.scenario.yml
make scenario-check S=manufacturing         # offline validation (no containers)
make gen-build                       # generator image (once)
make scenario-pipeline-check         # offline build of bdl-gateway with this overlay
make elastic-up elastic-apply dt-apply
make scenario-pipeline-apply       # bindplane apply + rollout of bdl-gateway (needs Bindplane profile and destinations applied)
make scenario-up                     # base gen-* with scenario EPS/SEED + scenario gen-* services
```

## 10. Demo walkthrough
1. `make scenario-up`; show the generator mix (`make gen-stats`).
2. In Bindplane, show the fleet by `site` label (after `make fleet-up N=10`).
3. DQL in Dynatrace: `fetch logs | filter bdl.scenario == "manufacturing" | summarize count(), by:{plant, production.line}`.
4. Inject a fault: `make fault-infra-incident` (node-02/03 saturation, link flaps); filter `ot.alarm == true`; show it per plant and line.
5. Compare volume: `make pipeline-measure SECS=60`.
6. Roll a config change to one group only (`make fleet-rollout GROUP=remote VARIANT=v2`) and roll it back.

## 11. Expected results
- Every record carries `plant`, `production.line`, `ot.zone`, `customer=demo-manufacturing-group`, `bdl.scenario=manufacturing` (offline build TESTED).
- Alarm records visible in Dynatrace with `dt.security_context` per plant (NOT-TESTED live).
- Elasticsearch volume lower than Dynatrace volume (base noise filter).
- Fleet shows plants as `site` label (NOT-TESTED live).

## 12. Cleanup commands
```bash
make scenario-down     # removes ONLY this scenario's own gen-* containers
make scenario-clean    # + deletes generated .build/scenario.*, .build/compose.scenario.yml, resets SCENARIO=base
make gen-up            # optional: recreate base generators with .env defaults (they keep scenario EPS until recreated)
make fleet-down        # only if you started the fleet for this scenario
```
Shared infrastructure (Colima, Elasticsearch, Splunk, SeaweedFS, Bindplane resources of other scenarios) is never stopped or deleted by these targets. No global `make down`/`make reset` is needed.
