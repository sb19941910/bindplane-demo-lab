# Scenario admiral-siem: betting operator, SIEM reduction (reference port of ~/admiral-demo)

Status tags: TESTED = verified offline here (`make scenario-check S=admiral-siem`), NOT-TESTED = needs live Bindplane/containers, UNSUPPORTED = not available in this lab.
All data is synthetic (documentation IP ranges, example.com, fake card numbers). Customer attribute comes from `${CUSTOMER}` in `scenario.env`.

## 1. Customer problem
A betting operator ships every security-adjacent log source to an Elastic SIEM and pays for volume, although only a small share is relevant for detections. Personal data of players (IBAN, phone, player id) must not leave the gateway, and operations still needs the full stream in Dynatrace.

## 2. Demo objective
Show the SIEM reduction story: classify each record as `siem.relevant`, mask player PII, send only relevant events to Elasticsearch (SIEM) and the full stream to Dynatrace, then show the measured volume difference.

## 3. Architecture
```mermaid
flowchart LR
  FW[firewall CEF] --> GW
  LX[linux auth/audit] --> GW
  NW[network SNMP-poll + syslog] --> GW
  AP[app + infra OTLP] --> GW
  GW[gateway + admiral-siem overlay: siem.relevant + PII masks] -->|siem.relevant only| ES[(Elasticsearch SIEM)]
  GW -->|full stream| DT[(Dynatrace)]
```

## 4. Required components
Shared: gateway, Elasticsearch/Kibana, Bindplane SaaS, Dynatrace destination. Scenario: `gen-adm-siem-fw`. Original assets stay in `~/admiral-demo` (not modified, not imported at runtime; no secrets copied).

## 5. Telemetry sources
| Admiral source | In this lab | Status |
|---|---|---|
| firewall CEF | `gen-security` + `gen-adm-siem-fw` | ported (generic generator) |
| Linux auth/syslog | `gen-security` | ported |
| network devices | `gen-network` | ported (proxy for VPN/proxy) |
| apps/infra | `gen-app`, `gen-infra` | ported |
| Windows Security, Entra ID sign-ins, EDR, WAF, VPN, Kubernetes audit | none | UNSUPPORTED in the generic generators; `~/admiral-demo/bindplane/build.py` has the full 9-source pipeline (reference only) |

## 6. Collector fleet
Not applicable: single gateway collector. For a fleet view use scenario `enterprise-it`.

## 7. Pipeline configuration
`pipeline.overlay.py` on the shared base pipeline `bdl-gateway` (sources OTLP, syslog UDP/TCP, HTTP; parse, enrich, redact, reduce). Offline build: `make scenario-pipeline-check` (TESTED).
Concepts ported from `~/admiral-demo/bindplane/build.py` (names and masks only, no values from `.env`):
- `post-parse` `adm-siem`: `siem.relevant` (firewall non-accept, sshd/sudo/auditd, link down, ERROR+).
- `pre-route` `adm-mask`: masks `AT<18 digits>` IBAN, `+43 xxx xxxxxxx` phone, `PL-<8 digits>` player id (all synthetic patterns).
- `dest:elasticsearch` `adm-es-siem-only`: only `siem.relevant` events.
- `dest:dynatrace` `adm-dt-tag`: marks the operations copy.
- `SAMPLE_DROP_RATIO=0` so SIEM relevance is the only reducer.

## 8. Destinations
`bdl-dest-elasticsearch` (SIEM view) and `bdl-dest-dynatrace` (operations, full stream).

## 9. Startup commands
```bash
make colima-up                       # once; profile bdl-lab only
make up   # shared infra (idempotent)
make scenario-use S=admiral-siem           # SCENARIO into .env, .build/scenario.env, .build/compose.scenario.yml
make scenario-check S=admiral-siem         # offline validation (no containers)
make gen-build                       # generator image (once)
make scenario-pipeline-check         # offline build of bdl-gateway with this overlay
make elastic-up elastic-apply dt-apply
make scenario-pipeline-apply       # bindplane apply + rollout of bdl-gateway (needs Bindplane profile and destinations applied)
make scenario-up                     # base gen-* with scenario EPS/SEED + scenario gen-* services
```

## 10. Demo walkthrough
1. `make scenario-up`; baseline: `make pipeline-live-reduce-off` is not needed, SIEM filter is part of the overlay.
2. `make pipeline-measure SECS=60`: input vs Elasticsearch output, reduction ratio.
3. Kibana: filter `bdl.scenario: admiral-siem` and `siem.relevant: true`; Dynatrace: same filter shows all records.
4. `make fault-security-incident`: brute force, scan, audit clear arrive in Elasticsearch, routine accepts do not.
5. Show masking with `PL-` or `AT` patterns (present only if the generator emits them; the generic generator emits emails and card numbers, covered by the base redaction).

## 11. Expected results
- Elasticsearch volume a fraction of Dynatrace volume (NOT-TESTED live; filter present in offline build TESTED).
- Security incident events present in Elasticsearch.
- The numbers differ from the original admiral demo because the generators differ; do not quote them as customer figures.

## 12. Cleanup commands
```bash
make scenario-down     # removes ONLY this scenario's own gen-* containers
make scenario-clean    # + deletes generated .build/scenario.*, .build/compose.scenario.yml, resets SCENARIO=base
make gen-up            # optional: recreate base generators with .env defaults (they keep scenario EPS until recreated)
make fleet-down        # only if you started the fleet for this scenario
```
Shared infrastructure (Colima, Elasticsearch, Splunk, SeaweedFS, Bindplane resources of other scenarios) is never stopped or deleted by these targets. No global `make down`/`make reset` is needed.
