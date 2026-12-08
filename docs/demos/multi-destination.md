# Demo: one pipeline, many destinations (Elastic, Splunk, Dynatrace)

Status tags: TESTED = run on this lab, NOT-TESTED = docs only, UNSUPPORTED.

## Components
| Destination | Compose | Bindplane type | Resource | Status |
|---|---|---|---|---|
| Elasticsearch + Kibana 8.17.4 (arm64) | `infrastructure/compose/elastic.yml` | `elasticsearch` v3 (plain bulk; `elasticsearch_otlp` is APM-server based, not used) | `bdl-dest-elasticsearch` | stack TESTED, apply TESTED, collector to ES NOT-TESTED (needs gateway) |
| Splunk Enterprise (HEC) | `infrastructure/compose/splunk.yml`, profile `splunk` | `splunkhec_v2` v3 | `bdl-dest-splunk` | see "Splunk spike" |
| Dynatrace (SaaS) | none (no local container needed) | `dynatrace_otlp` v5 (also exists: `dynatrace_v2` v4, Dynatrace-native endpoint/OAuth variant) | `bdl-dest-dynatrace` | NOT-TESTED (DT_ENV_ID/DT_API_TOKEN empty in .env) |

A `dynatrace.yml` compose module was deliberately not created: the destination is SaaS, a container would add nothing.

## Run
```
make elastic-up            # ES + Kibana + one-shot setup (ILM bdl-logs, template logs-bdl*-*, data views bdl-logs/bdl-all)
make elastic-apply         # renders .build/destinations/ (600) and `bindplane apply` of bdl-dest-elasticsearch
make elastic-verify ARGS="--min 100"
make splunk-up splunk-apply && make splunk-verify ARGS="--send-test"
make dt-apply dt-verify ARGS="--query bdl"
make elastic-down splunk-down     # volumes kept
```
Kibana http://127.0.0.1:5601 and ES http://127.0.0.1:9200 (user `elastic`, password from `.env`). Splunk Web http://127.0.0.1:8000 (`admin`).

## Secrets
Destination files in `configurations/destinations/` contain `${VAR}` placeholders only. `infrastructure/destinations/scripts/dest-apply.sh` expands them from `.env` into `.build/destinations/` (mode 600) and calls `bindplane apply`; Bindplane stores the values as `sensitive` (shown as `(sensitive)` on read). Avoid `"` and `\` in passwords/tokens. Kibana's encryption key comes from `KIBANA_ENCRYPTION_KEY` (.env), never hardcoded. A collector-side `${env:...}` reference was not tested and is not used.

## Demo flow
1. Show Kibana data view `bdl-logs` empty. 2. Attach the three destinations to the gateway config (pipeline-engineer). 3. Roll out, show the same event count in Elastic and Splunk (`*-verify`) and in Dynatrace. 4. Use per-destination processors (reduce for Elastic/Splunk, full for Dynatrace).

## Splunk: constraints (decision: optional, vendor-unsupported)
- Splunk publishes amd64 images only (`docker manifest inspect splunk/splunk:latest`: amd64). On this arm64 VM it runs emulated (Rosetta via binfmt, or QEMU). Splunk does not support this. `SPLUNK_PLATFORM=linux/amd64` must be set explicitly in `.env`; `make splunk-up` refuses otherwise. No silent fallback.
- Licence: image start requires accepting the Splunk General Terms (env in splunk.yml). Enterprise trial = 500 MB/day for 60 days, then the Free licence (500 MB/day, no authentication, reduced features). A Developer licence must be requested and installed by you. Nothing changes silently: check Settings > Licensing. (Docs-based, NOT-TESTED.)
- Memory: limit 4 GB (contract). Never run together with the full fleet.
- HEC runs on HTTPS with a self-signed certificate: the Bindplane destination uses `enable_tls` + `insecure_skip_verify` (lab only). Index `bdl_test` is created via REST by `infrastructure/destinations/scripts/splunk-setup.sh` (called by `make splunk-up`).

## Splunk spike result (2026-12-07, TESTED)
- Image `splunk/splunk:latest` (build 2026-11-12, x86_64): 7.82 GB on disk. First pull + start about 3 min; subsequent start to healthy (HEC `HEC is healthy`) 1 min 27 s.
- Emulation: process list shows `/mnt/lima-rosetta/rosetta ...` (Rosetta, Colima vz), `uname -m` in container = x86_64.
- RAM after start: about 1.3 GiB of the 4 GiB limit (idle, no ingest); CPU idle 5-10 %.
- HEC ingest: direct HEC event to `bdl_test` returned `Success`; REST search `index=bdl_test | stats count` returned 1 (`make splunk-verify ARGS=--send-test`). Via Bindplane collector: NOT-TESTED (gateway not yet available).
- Pitfall found: bind-mounting anything (even `:ro`) under `/opt/splunk` makes the image's ansible `chown -R` fail after a 60-retry loop (about 7.5 min), then restart. Index is therefore created via REST.
- Verdict: usable for demos on Rosetta. Fallback if it degrades under load: send to Splunk Cloud trial/remote instance via the same `bdl-dest-splunk` (change hostname/port/TLS), or drop the Splunk leg (profile is optional).

## Pass 2 (live, 2026-12-08)
TESTED through the managed `bdl-gateway`: Elasticsearch (docs with `bdl.pipeline`), Splunk (syslog/HTTP sources, retry and recovery when Splunk is stopped), Dynatrace logs/metrics/spans (DQL; Traces route added), S3 archive. See `docs/validation/report.md`.
