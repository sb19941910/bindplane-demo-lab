# Gap Analysis and Capability Verification (2026-12-07)

Evidence tags: TESTED = command run here; NOT-TESTED = docs only; UNSUPPORTED = docs/CLI show no support.

## 1. Product capability verification

| # | Capability | Finding | Status | Evidence |
|---|---|---|---|---|
| 1 | Bindplane AWS S3 destination: custom endpoint | Param `endpoint`: "Overrides the endpoint used to connect to S3 instead of constructing the endpoint from the region and bucket." Docs: "generally not needed", no mention of MinIO or path-style addressing. Static creds via `access_key`/`secret_key` (exporter v0.164.0+), else ambient AWS chain. | Param exists TESTED (`bindplane get destination-type aws_s3 -o yaml`); actual write to SeaweedFS/Garage NOT-TESTED | docs.bindplane.com/integrations/destinations/aws-s3 |
| 1a | S3 destination formats | Logs marshaler: `otlp_json` (default), `otlp_proto`, `sumo_ic`, `body`. Metrics/traces: `otlp_json`, `otlp_proto`. | TESTED (CLI) | same |
| 1b | Partition / compression | `partition` (minute/hour, exporter >=0.120), `partition_format` strftime default `year=%Y/month=%m/day=%d/hour=%H/minute=%M` (>=0.121), `compression` none or gzip, `storage_class`, `prefix`, `file_prefix`, `resource_to_prefix`. | TESTED (CLI) | same |
| 2 | AWS S3 Rehydration source: custom endpoint | **No endpoint parameter.** Params only: telemetry_types, region, bucket, prefix, starting_time, ending_time, delete_on_read, storage_enable, poll_size, batch_size, storage_directory. Docs: "collector must be able to reach the AWS S3 API for the configured region". | **UNSUPPORTED as a parameter** (TESTED CLI + docs). Workarounds NOT-TESTED, see 2a | `bindplane get source-type aws_s3_rehydration_v2 -o yaml` |
| 2a | Workarounds for non-AWS rehydration | (a) env var `AWS_ENDPOINT_URL_S3` / `AWS_ENDPOINT_URL` on the collector container: the AWS SDK for Go v2 honours these (SDK feature, not Bindplane doc), so may work if the receiver uses SDK default config; (b) DNS alias `<bucket>.s3.<region>.amazonaws.com` to the local store plus TLS trust (virtual-host style, hard); (c) real AWS S3 bucket for the rehydration leg; (d) custom OTel `awss3receiver` in a non-managed collector (upstream receiver has `endpoint` and `s3_force_path_style`) but breaks the "Bindplane-native" story. | NOT-TESTED, first spike | OTel contrib awss3receiver docs (upstream, not re-fetched) |
| 2b | Rehydration object layout/format | Objects must be OTLP JSON (gzip or plain, auto-detected). Key scheme not documented beyond prefix + time range. Practical consequence: produce data with the Bindplane S3 destination, marshaler `otlp_json`, default partition format. `body`/`sumo_ic`/`otlp_proto` output cannot be rehydrated. | Docs only, NOT-TESTED | docs.bindplane.com/integrations/sources/aws-s3-rehydration |
| 2c | Time range | `starting_time`, `ending_time` required, UTC, format `YYYY-MM-DDTHH:MM`. Only objects whose paths fall in the range are processed. Checkpointing needs persistent `storage_directory` (volume). Auth: standard AWS credential chain env vars. | Docs only | same |
| 2d | S3 event source | `aws_s3_event_v2` needs an SQS queue, so not usable with plain S3-compatible store. | NOT-TESTED | CLI description |
| 3 | Fleet: labels | `bindplane label` CLI, labels via `OPAMP_LABELS` env on the collector, config selector `matchLabels`. admiral-demo already uses this. | TESTED (usage in admiral build.py, CLI present) | |
| 3a | Rollouts | Standard rollouts (all editions): automatic growing batches starting at 3 collectors, auto-pause on errors. **Progressive rollouts (stages by labels, manual continue) are Enterprise.** `bindplane rollout start/status/pause/resume/update`. | CLI TESTED; license tier of the SE project NOT-TESTED | docs.bindplane.com/feature-guides/rollouts |
| 3b | Version history / rollback | Each edit creates a version; rollback = roll forward to a prior version (new version with old content); blocked if referenced component deleted. | Docs only, NOT-TESTED | same |
| 3c | Collector install via container + OPAMP env | Env `OPAMP_ENDPOINT`, `OPAMP_SECRET_KEY`, `OPAMP_LABELS`, `OPAMP_AGENT_NAME` used by admiral-demo with `observiq/bindplane-agent:1.113.1` (worked on 30.11 per RUNBOOK). The docs page I fetched did not list the vars (page 404/overview); relying on working admiral usage. | Usage TESTED historically (not re-run today) | admiral docker-compose.yml |
| 3d | Collector image on arm64 | `observiq/bindplane-agent:1.113.1`: amd64, arm64, ppc64le. Also local: `ghcr.io/observiq/bindplane-agent:1.111.0`, `ghcr.io/dynatrace/dynatrace-otel-collector/...:0.59.0`, `otel/opentelemetry-collector-contrib:0.164.0`. | TESTED (`docker manifest inspect`) | |
| 4 | Dynatrace destination | Two types exist: `dynatrace_otlp` v5 (deployment_type SaaS/ActiveGate/custom URL, env id, API token) and `dynatrace_v2` v4. admiral-demo uses `dynatrace_otlp` SaaS with `cumulative_to_delta` for metrics. | TESTED existence (CLI); end-to-end ingestion was shown in admiral; not re-run | |
| 5 | Splunk Enterprise on ARM64 | Official `splunk/splunk` image is x86-64 only (manifest shows amd64 only for `splunk/splunk:latest`). Splunk staff: Enterprise not available for ARM. Universal Forwarder has an arm64 image but cannot be an HEC receiver. Option: run amd64 image under Rosetta/QEMU (Colima has rosetta true) – unsupported by Splunk, slow, needs about 4+ GB, and 10.x images need `SPLUNK_GENERAL_TERMS=--accept-sgt-current-at-splunk-com`. Licensing: Enterprise trial 60 days, then Free (500 MB/day, no auth features); HEC works. | amd64-only TESTED (manifest); run under emulation NOT-TESTED | Docker Hub, Splunk community threads |
| 6 | Elastic/Kibana arm64 | `elasticsearch:8.17.4` amd64+arm64; `kibana:8.17.4` amd64+arm64. Already ran in admiral. Basic license self-generated. | TESTED manifest | |
| 7 | MinIO | Community edition: Docker images and binaries stopped (Oct 2025), maintenance mode 3 Dec 2025, reportedly archived/not maintained from Feb 2026 (single blog source; verify on GitHub). **Do not use as default.** AIStor Free exists (different license). | NOT-TESTED, from web reports | itsfoss, dev.to, linuxiac |
| 7a | SeaweedFS | Apache-2.0, active; image `chrislusf/seaweedfs:4.51` **already pulled locally**, manifest has arm64. Reported 4.48 in Sept 2026. | arm64 TESTED (manifest of 4.51); S3 behaviour NOT-TESTED | |
| 7b | Garage | AGPLv3, `dxflrs/garage:v2.3.0` has arm64. Lightweight, but strictly path/vhost style needs config; S3 compat gaps (e.g. some bucket/lifecycle APIs). | arm64 TESTED; compat NOT-TESTED | |
| 7c | RustFS | Apache-2.0, `rustfs/rustfs:latest` has arm64; alpha/beta as of spring 2026, GA claim unverified. | arm64 TESTED; maturity NOT-TESTED | |

Recommendation for S3: **SeaweedFS primary, Garage fallback**, plus a spike that proves (1) Bindplane S3 destination with `endpoint` against SeaweedFS and (2) rehydration through `AWS_ENDPOINT_URL_S3`. If (2) fails, fallback is a real AWS S3 bucket for rehydration or a clearly labelled "simulated rehydration" through a file/OTLP replay.

## 2. Gap table (reference demo vs lab goal)

| Gap | Severity | Impact | Proposed fix | Owner |
|---|---|---|---|---|
| G1 Rehydration source has no endpoint param | **Blocker for fully local rehydration** | Core "archive then rehydrate" story | Spike env-var override; fallback real S3 | storage-rehydration-engineer |
| G2 Splunk Enterprise amd64 only | **Blocker/High** for local Splunk | 2nd destination demo | Run amd64 under Rosetta as optional profile with 4 GB cap; else Splunk Cloud trial or HEC mock; label as unsupported | destination-engineer |
| G3 VM too small (16 GiB, shared with k3d lab) | High | ES 3 GB + Splunk 4 GB + S3 + collectors exceeds comfortable | New profile `bdl-lab` 8-10 CPU, 32 GiB (see budget) | infrastructure-engineer |
| G4 Secrets inlined into applied Bindplane YAML (`.secrets/bp.yaml`) | High | Plaintext creds on disk; blocks publishing patterns | Use Bindplane `secret` resources or env-referenced params; keep generated output under git-ignored `.build/` with 600 | pipeline-engineer + destination-engineer |
| G5 Hardcoded names (`admiral-*`, container_name, `customer=admiral-demo`) | High | Not customer-customizable, cannot run two stacks | Variables via `.env` + scenario overlays; drop `container_name` | infrastructure, pipeline |
| G6 No S3/archive path in admiral | High | New build | New compose module + `aws_s3` destination | storage-rehydration |
| G7 Shared Bindplane project (other SEs' configs visible) | Medium | Name collisions, accidental edits/deletes | Prefix `bdl-`, label `lab=bindplane-demo-lab`, never `delete` unscoped | fleet-management |
| G8 Fleet demo needs ~10 collectors; admiral has 1 | Medium | RAM: bindplane-agent 816 MB image, 128-256 MB runtime each | Generate N collector services via compose `scale` or profile; mem_limit 192m | fleet-management |
| G9 Progressive rollouts license unknown | Medium | Staged rollout demo | Check project license; fall back to standard rollouts | fleet-management |
| G10 No `.env.example`, minimal `.gitignore`, no git/GitHub | Medium | Cannot publish | Create; ask user for GitHub repo URL/auth | enablement |
| G11 Splunk/Elastic version pins mixed (ES 8.17.4 pre-9.x) | Low | Older but works on arm64 | Keep 8.17.x for stability | destination |
| G12 Colima rosetta on but amd64 emulation performance untested | Low | Splunk | Benchmark in spike | infrastructure |
| G13 Dynatrace destination is optional but token required | Low | Demos without DT | Keep optional profile | destination |
| G14 Running Colima profile shared with k3d `lab-telemetry-lab` | Low | RAM contention | Ask user before stopping; use separate profile | infrastructure |

## 3. Open questions (need user)
1. GitHub owner/repo URL and auth (SSH, gh login or PAT).
2. May we create a new Colima profile `bdl-lab` (32 GiB) next to `dynatrace-lab`, and stop `dynatrace-lab` while it runs? (Currently Running with a k3d lab.)
3. Credentials for the lab: Bindplane project/API key (already in profile `default`, reuse?), DT tenant token (optional), Splunk acceptance of amd64 emulation.
4. Is the Bindplane SE project licensed for Enterprise (progressive rollouts)?
