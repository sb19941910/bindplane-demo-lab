# Scenario financial-services: security telemetry, Splunk, Dynatrace, S3 archive, SIEM optimisation

Status tags: TESTED = verified offline here (`make scenario-check S=financial-services`), NOT-TESTED = needs live Bindplane/containers, UNSUPPORTED = not available in this lab.
All data is synthetic (documentation IP ranges, example.com, fake card numbers). Customer attribute comes from `${CUSTOMER}` in `scenario.env`.

## 1. Customer problem
A bank pays for SIEM ingest by volume while most firewall and authentication events carry no security value. Regulators (DORA, PCI-DSS) require full-fidelity retention, and incident response sometimes needs old raw data back. Application and infrastructure teams work in Dynatrace and should not be blocked by the SIEM.

## 2. Demo objective
Show SIEM cost optimisation (Splunk receives only siem.relevant events), a complete cheap archive in S3, rehydration of an incident window back into a destination, and masking of IBAN/card data before anything leaves the gateway.

## 3. Architecture
```mermaid
flowchart LR
  FW[firewalls CEF] --> GW
  AU[auth/audit syslog] --> GW
  AP[app + infra OTLP] --> GW
  GW[gateway + financial-services overlay] -->|siem.relevant only| SP[(Splunk)]
  GW -->|full fidelity| S3[(S3 archive SeaweedFS)]
  GW -->|app + infra| DT[(Dynatrace)]
  GW -->|reduced| ES[(Elasticsearch)]
  S3 -->|rehydrate window| RH[rehydrator collector]
  RH --> ES
```

## 4. Required components
Shared: gateway, Elasticsearch, SeaweedFS (profile storage), Splunk (profile splunk, amd64 emulated, 4 GB; do not combine with fleet 20), Dynatrace destination (optional), rehydrator (`make rehydrate-up`). Scenario: `gen-fin-fw`, `gen-fin-auth`.

## 5. Telemetry sources
| Source | Generator | Content |
|---|---|---|
| firewalls | `gen-fin-fw`, `gen-security` | CEF allow/deny/IPS over syslog UDP 5514 |
| auth/audit | `gen-fin-auth`, `gen-security` | sshd, sudo, auditd, brute force and audit-log-clear faults (TCP 5515) |
| network | `gen-network` | netdev syslog and SNMP-poll JSON |
| apps/infra | `gen-app`, `gen-infra` | OTLP to Dynatrace |

UNSUPPORTED in the generator: Windows Security events, Entra ID, EDR (see `admiral-siem` for the concept port).

## 6. Collector fleet
Fleet overlay `fleet.overlay.yml`: collectors named `bdl-fin-<dc1|dc2|branch>-<group>-<n>` with `zone` label. The `security` and `remote` groups carry the security story (`make fleet-rollout GROUP=remote VARIANT=v2`). Needs OpAMP vars (NOT-TESTED live). Keep `N<=10` while Splunk runs.

## 7. Pipeline configuration
`pipeline.overlay.py` on the shared base pipeline `bdl-gateway` (sources OTLP, syslog UDP/TCP, HTTP; parse, enrich, redact, reduce). Offline build: `make scenario-pipeline-check` (TESTED).
- `post-parse` `fin-tag`: `compliance.frameworks`, `siem.relevant`, MITRE `threat.technique.id` (T1110 brute force, T1070.001 log clear, T1046 scan).
- `pre-route` `fin-mask`: IBAN masking (on top of base email/card redaction).
- `dest:splunk` `fin-splunk-siem-only`: drops everything not `siem.relevant`.
- `dest:dynatrace` `fin-dt-context`: `dt.security_context=fin-security`.
- routes: CEF and auth to Splunk, S3 and Elasticsearch; HTTP to Splunk and S3; OTLP to Dynatrace and S3. S3 has no filters (full fidelity).

## 8. Destinations
`bdl-dest-splunk` (HEC), `bdl-dest-s3` (SeaweedFS, `AWS_ENDPOINT_URL_S3` for rehydration), `bdl-dest-dynatrace`, `bdl-dest-elasticsearch`.

## 9. Startup commands
```bash
make colima-up                       # once; profile bdl-lab only
make up PROFILES="splunk storage"   # shared infra (idempotent)
make scenario-use S=financial-services           # SCENARIO into .env, .build/scenario.env, .build/compose.scenario.yml
make scenario-check S=financial-services         # offline validation (no containers)
make gen-build                       # generator image (once)
make scenario-pipeline-check         # offline build of bdl-gateway with this overlay
make elastic-up elastic-apply splunk-up splunk-apply s3-up archive-apply dt-apply
make scenario-pipeline-apply       # bindplane apply + rollout of bdl-gateway (needs Bindplane profile and destinations applied)
make scenario-up                     # base gen-* with scenario EPS/SEED + scenario gen-* services
```

## 10. Demo walkthrough
1. `make scenario-up`; `make fault-security-incident` (brute force, port scan, audit clear).
2. Splunk search: `index=* bdl.scenario=financial-services | stats count by threat.technique.id`: only relevant events, MITRE-tagged.
3. Volume story: compare S3 object count (`make s3-inspect`) with Splunk event count over the same minutes; run `make pipeline-measure SECS=60`.
4. Rehydration: `make demo-rehydrate START=<ts> END=<ts> DEST=bdl-dest-elasticsearch` (see `docs/demos/rehydration.md`) and find the incident window in Elasticsearch.
5. DQL for ops: `fetch logs | filter bdl.scenario == "financial-services" | summarize count(), by:{service.name}`.
6. Show masking: no IBAN pattern in any destination.

## 11. Expected results
- Splunk volume well below S3 volume (SIEM optimisation), S3 holds all records (live NOT-TESTED; offline filter present in built config TESTED).
- Rehydrated window re-appears in the chosen destination (rehydration flow documented as tested in `docs/demos/rehydration.md`, not re-run for this scenario).
- Brute force events tagged T1110 with `siem.relevant=true`.

## 12. Cleanup commands
```bash
make scenario-down     # removes ONLY this scenario's own gen-* containers
make scenario-clean    # + deletes generated .build/scenario.*, .build/compose.scenario.yml, resets SCENARIO=base
make gen-up            # optional: recreate base generators with .env defaults (they keep scenario EPS until recreated)
make fleet-down        # only if you started the fleet for this scenario
```
Shared infrastructure (Colima, Elasticsearch, Splunk, SeaweedFS, Bindplane resources of other scenarios) is never stopped or deleted by these targets. No global `make down`/`make reset` is needed.
