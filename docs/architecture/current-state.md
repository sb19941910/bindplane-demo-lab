# Current State (audit 2026-12-07, read-only)

Status legend: TESTED = observed on this machine (command output), NOT-TESTED = from docs only, UNSUPPORTED = docs/CLI say no.

## 1. Host and container runtime

| Item | Finding | Status |
|---|---|---|
| Host | Mac arm64 (`uname -m` = arm64), M4 Pro, 48 GB RAM (per brief) | TESTED (arch) |
| Colima | v0.10.3, profile `dynatrace-lab`: 8 CPU, 16 GiB, 100 GiB disk, aarch64, vmType vz, rosetta true, binfmt true, virtiofs, runtime docker, k8s disabled, `autoActivate: false` | TESTED |
| Profile state | **`colima list` shows Running** (brief said stopped). Running containers: `lab-ai-app`, `k3d-lab-telemetry-lab-server-0` (1.0 GiB), `k3d-lab-telemetry-lab-serverlb`. No admiral-* containers running. | TESTED |
| Docker contexts | `colima-dynatrace-lab` (active, unix:///Users/steffen.balke/.colima/dynatrace-lab/docker.sock), `default` (/var/run/docker.sock). Only one daemon is actually used. | TESTED |
| PATH | colima, docker, docker-compose, kubectl, helm, k3d, jq, yq, task live in `~/.local/bin`. Not necessarily on non-interactive PATH. admiral Makefile does `export PATH := $(HOME)/.local/bin:$(PATH)`. All our Makefiles must do the same. | TESTED |
| Disk | 61 images (10.9 GB, 89% reclaimable), 25 volumes (15.7 GB) in the VM. | TESTED |
| Other projects sharing the VM | `lab/*` images, `vodafone-demo-*` images, k3d cluster `lab-telemetry-lab`, `chrislusf/seaweedfs:4.51` already pulled, `lab/s3-housekeeping`. Resource contention risk with a second compose project. | TESTED |

Implication: 16 GiB VM is too small for the full lab (see target-state budget); the lab needs its own profile or a resized profile.

## 2. Bindplane CLI and server

- `/usr/local/bin/bindplane`: client v1.105.0 (2026-11-09); server it talks to is `v0.0.0-SNAPSHOT-ada6605` (2026-12-01), i.e. a Bindplane Cloud/SaaS build. TESTED
- Profile: one profile `default` (current). Contents not printed (may hold API key). TESTED
- Subcommands: add, admin, apply, copy, create, delete, get, help, init, install, label, migrate, migrate-configuration, profile, rollout (pause/resume/start/status/update), secret, serve, skill, sync, update, upload, user, version. `install collector` only prints an install command. TESTED
- Shared project: `bindplane get configurations` currently lists 6 configs belonging to other demos (`ai-observability-*`, `k3s*`, `labexample_chelsea`, `vodafone-demo-gateway`). **No `admiral-demo-gateway` config is present now** (not in the list). Everything we create must be prefixed (`bdl-`) and labelled to avoid collisions. TESTED
- Destination types available (relevant): `aws_s3` v4, `enhance_indexing_s3`, `azure_blob`, `file`, `dynatrace_otlp` v5, `dynatrace_v2` v4, `elasticsearch` (legacy) v3, `elasticsearch_otlp` v3, `splunkhec_v2` v3, `kafka_otlp_destination_v2`. TESTED
- Source types (relevant): `aws_s3_rehydration_v2` v2, `aws_s3_event_v2` (SQS), `azure_blob_rehydration_v2`, `google_cloud_storage_rehydration`, `file_v2`, `syslog`, `http`, `otlp`, `kafka_otlp_source_v2`. TESTED
- `~/bindplane/`: `bindplane.zip` (94 MB) = NOTICE files + licenses + a 226 MB `bindplane` binary dated 2026-11-09 (the Bindplane server/CLI binary, likely the offline/self-hosted distribution; same build date as client 1.105.0). `licenses/`, NOTICE*, are third-party license texts. Not extracted, not run. A self-hosted Bindplane would need its own license key and a datastore (not assessed). NOT-TESTED

## 3. ~/admiral-demo (reference implementation, not a git repo)

Layout: `docker-compose.yml`, `Makefile`, `bindplane/build.py` (311 lines), `gen/gen.py` (513 lines, one image, `SOURCE` env selects generator), `stats/stats.py`, `elastic/{setup.sh,template-*.json,pipeline-ecs.json}`, `control/faults.json`, `scripts/{es.sh,report.py}`, `dynatrace/*.json|py` (dashboard, notebook, workflow, 4 detectors), `docs/` (Word run-of-show + node_modules), `architecture.md`, `discovery.md`, `RUNBOOK.md`.

### Data plane (compose project `admiral-demo`)
- `collector`: `observiq/bindplane-agent:1.113.1` (multi-arch incl. arm64, TESTED via `docker manifest inspect`), OpAMP via env `OPAMP_ENDPOINT`, `OPAMP_SECRET_KEY`, `OPAMP_LABELS` (`configuration=admiral-demo-gateway,...`), `OPAMP_AGENT_NAME`; volumes `logs` (ro) and `collector-storage`; no host ports (generators reach it on compose network); 768 MB limit.
- `elasticsearch` + `kibana` 8.17.4 (arm64 images exist, TESTED manifest; Kibana arm64 TESTED manifest), ES heap 2 GB / limit 3 GB, Kibana 1 GB, ports 9200 and 5601 published, security on (password from env), `elastic-setup` one-shot curl container (idempotent templates + ingest pipeline).
- 10 generators `gen-*` (python:3.12-alpine, 64 MB each, YAML anchor `x-gen`), EPS per env var, deterministic `SEED`, faults hot-toggled through `control/faults.json` (bind-mounted ro). Output: syslog UDP 5514/5516, TCP 5515, HTTP 8081-8083, OTLP 4317/4318, files in shared `logs` volume.
- `elastic-stats`: polls ES doc/byte counts, pushes to Dynatrace metrics API.
- Reported idle footprint about 6 GB (architecture.md estimate). Not measured now (stack not running).

### Pipeline logic (`bindplane/build.py`)
Generates JSON (valid YAML) for `bindplane apply`: 2-3 Destination resources + 1 Configuration (`apiVersion v2`) with 10 sources, each with a custom OTTL transform (parse, ECS normalisation, `enrich()` sets `source.name`, `customer`, `demo.mock`, `siem.relevant`) then a shared `mask-pii` processor. Fan-out: every source routes logs to all destinations; per-destination processors: Elastic-SIEM gets `filter-by-condition` (drop `siem.relevant != true`), Elastic-before gets nothing (baseline), Dynatrace gets `cumulative_to_delta`, host.name fix, `log_dedup_v2`, optional `--live-drop-debug` processor. Flags: `--with-dt`, `--fw-metrics`, `--live-drop-debug`. Rollout via `bindplane rollout start <config>`.

### Make targets
colima, up, down, reset, status, bindplane, bindplane-dt, live-drop-debug, live-undo, fault-{bruteforce,auditclear,shopcrash,matchday,off}, verify, savings.

### Reusable vs customer-specific

| Component | Reuse | Notes |
|---|---|---|
| Collector service + OPAMP env pattern | Yes, as is | Make image tag/labels env-driven |
| `build.py` structure (p(), custom(), enrich(), MASK, routes) | Yes, refactor into library | Remove hardcoded `admiral-demo` names, `ENV` parsing of .env by hand |
| gen.py engine (EPS, SEED, faults, UDP/TCP/HTTP/file emit) | Yes | Domain content (betting, Austrian names, ADM-* hosts) is overlay material |
| Elastic stack + setup.sh | Yes | Dedicated index names `logs-admiral.*` are hardcoded |
| faults.json mechanism | Yes | Good basis for scenario "events/faults" |
| stats.py, report.py, `dynatrace/*` | Partly | Cost model and DT assets are Admiral-specific |
| docs/ (node_modules, Word doc) | No | Not part of the lab |

### Hardcoded values and credentials (locations only)
- `.env` (mode 600): Elastic password, Bindplane secret key and OpAMP endpoint, DT env id/token, prices. Exists. Contents not read.
- `.secrets/bp.yaml`: generated by `make bindplane*`; **contains the Elastic password and DT API token in plaintext** (as `build.py` inlines them into Destination params). `.gitignore` covers `.env`, `.secrets/`, `data/`. Not read.
- `docker-compose.yml` line ~59: Kibana `XPACK_ENCRYPTEDSAVEDOBJECTS_ENCRYPTIONKEY` hardcoded literal (labelled "local only"). Low risk, still flag for the publish scan.
- `bindplane/build.py`: Elastic `user="elastic"`, password read from `.env`; endpoint `http://elasticsearch:9200`, destination names and `customer=admiral-demo` hardcoded.
- Makefile `reset` and `scripts/es.sh` source `.env` and call `docker exec admiral-es` (container name hardcoded).
- `docker-compose.yml`: `container_name:` set on all services (blocks running two copies of the project).
- `docs/~$miral_Demo_Run_of_Show.docx` is an Office lock file; exclude from any copy.

### Architectural observations
1. Single plane: Bindplane SaaS is the management plane; all data-plane pieces are in one compose file with fixed container names and published ports 9200/5601.
2. Secrets are baked into the applied Bindplane resource YAML instead of Bindplane secret/env references (see gap analysis).
3. Mixed-case: the "before" baseline is a second Elastic destination; no S3/archive path exists. `architecture.md` mentions an optional MinIO profile that was never built.
4. `.gitignore` is minimal (3 lines), no `.env.example`.

## 4. Git / GitHub
- `~/admiral-demo` and `~/bindplane-demo-lab` are not git repos. `git` is `/usr/bin/git`; `glab` not installed; global git identity not checked. No remote known.
- To publish we need: GitHub owner/repo path (URL), auth method (SSH key, `gh auth login`, or a personal access token with `repo` scope; CI runs on GitHub Actions hosted runners), default branch name, and visibility. Nothing is known yet.
