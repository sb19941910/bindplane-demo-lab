# Known limitations (validation view)

Written by the validation-engineer from independent re-runs on 2026-12-07 (commit 4c63ea9, not pushed). Companion to `report.md`.
Tags: NOT-TESTED (could not run here), DEFECT (broken or misleading as shipped, fix proposed), LIMIT (by design or vendor constraint).

## A. NOT-TESTED because no OpAMP endpoint/secret key is configured

`BINDPLANE_OPAMP_ENDPOINT` and `BINDPLANE_SECRET_KEY` are empty in `.env` (length check only). Everything that needs a connected collector is therefore unverified:

- Managed gateway (`gateway` service): OpAMP registration, config pull of `bdl-gateway`, parse/enrich/redact processors on live data, noise filter and sampling, routing to Elasticsearch/Splunk/S3/Dynatrace, `make pipeline-measure`, `pipeline-live-*` effect on data.
- Fleet (`make fleet-up/scale/failure/recover/rollout/rollback/break/heal`): registration, label-based config assignment, identity persistence, rollout and rollback behaviour. The five `bdl-fleet-*` configs and `bdl-dest-fleet-otlp` were never applied (`bindplane get configurations` shows only `bdl-gateway` from this repo), so server-side validation of those YAMLs is also untested.
- Managed rehydration: `bdl-rehydrate` config and the `rehydrator` service (`make rehydrate-apply/up`, `demo-rehydrate`).
- Archive through the gateway: `bdl-dest-s3` is not applied; no `archive/` objects exist, only synthetic and spike objects under `spike/`.
- Scenario runtime (`make scenario-up`, `scenario-pipeline-apply`).
- Gateway to destination delivery for Elasticsearch and Splunk. Elasticsearch holds 3,519 documents in `logs-bdl-default`, but their provenance is unknown (`elastic-verify` has no time window), so they are not accepted as evidence.

## B. NOT-TESTED because no Dynatrace credentials

`DT_ENV_ID` and `DT_API_TOKEN` are empty. `bdl-dest-dynatrace` is not applied, `make dt-apply`, `dt-verify` and the OTLP path to Dynatrace are untested. `make dest-render` silently skips it ("skip dynatrace: DT_ENV_ID unset", exit 0).

## C. Defects (as shipped)

| # | Severity | Where | Problem | Proposed fix |
|---|---|---|---|---|
| D1 | High | `infrastructure/storage/rehydrate-standalone.sh:11` (`--config /spike/read.yaml`) | `make rehydrate-standalone` has no checkpoint (`storage:` missing). Second run over the same window re-processes all objects (measured: run1 3, run2 3). README capability table and `docs/demos/rehydration.md:41` claim "checkpoint prevents duplicates (TESTED)"; that is true only for `spike/read-ckpt.yaml` run through `spike/run-read.sh` (measured: run1 3, run2 0). | Point the script at a checkpointed config (`read-ckpt.yaml` plus a named volume `-v bdl_rehydrate-ckpt:/ckpt --user 0`), or correct the docs. |
| D2 | High | same script and `spike/read.yaml:6` | Prefix is hard-coded `spike`, while the archive destination (`configurations/archiving/bdl-dest-s3.yaml:17`) and `bdl-rehydrate` write/read prefix `archive`. Objects produced by `make demo-archive` cannot be replayed with `make rehydrate-standalone`; the demo story in `docs/demos/rehydration.md` only works on the spike objects. | Add a `PREFIX` variable (`s3_prefix: ${env:RH_PREFIX}`) defaulting to `archive`. |
| D3 | Medium | `infrastructure/storage/rehydrate-standalone.sh:6` | The receiver finishes ("Finished rehydrating objects") but the collector never exits, so the `exec docker run` blocks forever. A leftover container `bold_black` (image bindplane-agent, `/spike/read.yaml`) was found running 17+ minutes on `bdl-net`, outside the `bdl-` naming and not removable by any make target. | Run with `--stop-timeout` and a watchdog that stops after the "Finished" log line, or document Ctrl-C; always pass `--name bdl-...`. |
| D4 | Medium | `Makefile:37,43,45` (`down`, `ps`, `logs`; also `scripts/reset.sh`) | They use `PROFILES="splunk storage dt"`. Profiles `fleet`, `rehydrate` and `scenario` are missing, and no service uses `dt`. Verified with a throwaway compose project: `down` without a profile leaves profiled services running. So `make down` leaves fleet-*, `rehydrator` and scenario containers up and `make ps` hides them. Prompt 10 level 3 and README "Cleanup" assume `make down` stops the stack. | `PROFILES="splunk storage fleet rehydrate scenario"` for `down`, `ps`, `logs`, `reset` (or `--profile '*'`). |
| D5 | Medium | volume `bdl_elasticsearch-data` vs `infrastructure/compose/core.yml:7` (`labels:`) | Existing volume carries label `com.docker.compose.volume=elasticsearch-data` and no `lab` label (created by an earlier layout). Every `compose run` (e.g. `make elastic-up` kibana-setup) prints `Volume "bdl_elasticsearch-data" exists but doesn't match configuration. Recreate (data will be lost)?`. Non-interactive it defaults to no; an interactive "y" destroys Elasticsearch data. | Remove the `labels:` from the volume definitions or create volumes with exactly the compose labels in `scripts/ensure-core.sh`; for this volume, one-time `docker volume` migration by the owner (not done here). |
| D6 | Low | `claude/ci/secret-scan.sh` | Scans files only, not git history, although the workflow checks out `fetch-depth: 0`; its exclusion filter drops any line containing `example`, `dummy`, `changeme` or `$VAR`. | Add a history pass (see `tests/lib/secret_scan.py`) and narrow the exclusions. |
| D7 | Low | `scripts/doctor.sh:46` | With placeholder `.env` it prints only "compose config invalid", not the reason (required variable `ELASTIC_PASSWORD` missing). | Print the first line of `compose config -q` stderr and hint `make env`. |
| D8 | Low | `README.md` Quick start | `make up` (no profile) already starts the gateway, Elasticsearch, Kibana and the four generators, so `make gen-up` is redundant and generators send before `pipeline-apply`. | Reorder or drop `make gen-up`; state that `make up` starts generators. |
| D9 | Low | `.env` | Lacks `SAMPLE_DROP_RATIO` (doctor WARN). `make env` adds it. | Run `make env` (idempotent). |
| D10 | Info | `elastic-verify.sh`, `make elastic-verify` | Passes on stale data; no time window, so it cannot prove current ingestion. | Add `--since 5m` using `@timestamp` range. |

## D. Limits and security notes

- Splunk runs amd64 under emulation (vendor unsupported), 4 GB, Free licence after the 60-day trial. Splunk HEC and management ports use a self-signed certificate. TLS verification is skipped in two places: `configurations/destinations/bdl-dest-splunk.yaml:17` (`insecure_skip_verify: true`, lab only, documented in `docs/demos/multi-destination.md`) and every `curl -k` in the verify scripts. Do not copy this to a customer environment.
- Elasticsearch and Kibana use plain HTTP on 127.0.0.1 (`xpack.security.http.ssl.enabled: false`). Credentials travel unencrypted on loopback and on `bdl-net`.
- Secrets exist in clear text in three local places by design: `.env` (mode 600), rendered files in `.build/` (mode 600, dir 700), and container environments (visible with `docker inspect` to anyone with Docker access). Bindplane stores destination secrets as sensitive and does not return them on read (verified for Elasticsearch and Splunk).
- Admin surfaces published on loopback: Splunk management 8089, SeaweedFS master 9333. Not exposed beyond 127.0.0.1 (verified).
- Rehydration filter is the archive partition (minute, end inclusive, start must be at least one minute before end), not the record timestamp. Original `Timestamp` is preserved, `ObservedTimestamp` is 0.
- Persistence test restarts a single container (`compose restart`). It proves data survives a process restart on the named volume, not a container re-creation (`rm`/`up`), which was excluded on purpose.
- `high-volume` profile produced roughly 1,800 app log events per second per generator in this run (base EPS 10); keep it away from a shared laptop session without a sink.
- yamllint and actionlint are not installed on the host. yamllint was run from a scratch venv (clean). actionlint was not available; the workflow was only parse-checked.

## Pass 2 (live) additions
- Progressive rollouts: UI only, NOT-TESTED. Fleet rollback via CLI is a re-apply of known-good YAML, not the UI action.
- Rehydration is at-least-once: after a restart the last partition may replay (about 3270 events seen). Replaying into an index that already holds the live data duplicates it. Use a separate index.
- Rehydration `ending_time` includes the end minute partition.
- Splunk receives only syslog/HTTP sourced events (security, network) by design; app/infra logs go to Elasticsearch, Dynatrace and S3.
- The archive is many tiny objects (about 350 bytes each, one per OTLP request); S3 object count grows fast (about 27k in the first day).
- Dynatrace token has no `logs.read`: `make dt-verify` cannot be used; verify through DQL (MCP or dtctl). Spans carry no `service.namespace` or `bdl.*` attributes in Grail; match on `span.name`/`service.name`, which the shared tenant also contains from other demos.
- Elasticsearch `@timestamp` of gateway documents is stored as a string epoch (observed `"1796715884759.94942"`); works for ILM/ranges but check mapping if Kibana time filters misbehave.
- Collector detection of a stopped container takes up to about 2 min; rollout and failure states lag the UI.
- Parallel runs of tests/scenario switches on the same `.env` interfere (see report, pass 2).

## E. Gateway and Edge Fleets (fleet-management-engineer, 2026-12-08)

- TESTED live: Gateway resource `bdl-gateway` (2 collectors, label `gateway=bdl-gateway`, nginx L4 load balancer), five Edge Fleet resources with label-joined members, move between fleets, scale 5 to 10 with auto-join, failure/recover, break/heal, rollback, gateway collector stop/start with data still flowing. Section 6 of `docs/demos/fleet-management.md` has the evidence.
- LIMIT: the Edge/Gateway role of a Configuration is not settable in YAML (`spec.role`, `collectorRole`, `collector_role` are rejected as invalid keys; a `role` label is accepted but is only an ordinary label). The server nevertheless accepts `bdl-gateway` as the Gateway's configuration. The UI role badge for it was not checked.
- LIMIT: `OPAMP_LABELS` is a bootstrap value. Collectors whose identity volume predates the Fleet model keep `configuration=<cfg>` and have no `fleet=` label until `make fleet-migrate` runs (done here). New identities join by label alone.
- LIMIT: the load balancer is L4 nginx (no gRPC-aware balancing): connections, not requests, are spread.
- NOT-TESTED in this run: Splunk (not started, memory), progressive rollout (UI only). Unused volume `bdl_gateway-data` (old single gateway identity) was left in place; remove with `docker volume rm` after approval.
