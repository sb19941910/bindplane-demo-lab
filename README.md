# Bindplane Demo Lab

A local, reproducible lab for demonstrating Bindplane (OpenTelemetry pipeline and fleet management) to customers. It runs on one Mac (Colima, Docker) and connects to Bindplane Cloud for management. It is built to be adapted per customer through scenario overlays, with Claude Code prompts that automate the adaptation.

## What it shows

- Central management of many collectors (labels, configuration per group, rollouts, version history).
- Fleet management on the real Bindplane screens: 5 Edge Fleets (`bdl-fleet-<group>`, joined by label `fleet=`) and one Gateway (`bdl-gateway`: two gateway collectors behind a load balancer).
- One gateway pipeline with filtering, sampling, PII redaction and routing to several destinations (Elasticsearch, Splunk, Dynatrace, S3).
- SIEM cost optimization: reduce the volume sent to the SIEM, keep the raw data cheaply in S3.
- Archive to S3 and native rehydration of a time window back into an analytics destination.

## Architecture

<p align="center"><img src="docs/images/architecture.svg" alt="Architecture: Bindplane Cloud management plane above a local data plane with generators, gateway and fleet collectors, and Elasticsearch, Splunk, Dynatrace and S3 destinations" width="100%"></p>

Two planes, separate on purpose:

- **Management plane (Bindplane Cloud).** Holds collector inventory, configurations, rollouts and version history. Collectors connect to it outbound over OpAMP, pull their config and report health. **No telemetry flows through Bindplane Cloud.**
- **Data plane (your Mac).** Everything runs in the Colima profile `bdl-lab` on the network `bdl-net`. Generators and the five Edge Fleets send to the Gateway `bdl-gateway` (load balancer `gateway` in front of two gateway collectors), which filters, redacts, samples and fans out to the destinations. The S3 archive can be replayed through a native rehydration source.
- The management plane is reached only through the `bindplane` CLI or OpAMP. The data plane is managed only through Docker Compose via `make`. Data-plane containers hold the OpAMP secret key, never Bindplane API keys.
- The full contract (names, ports, variables) is in `docs/architecture/target-state.md`.

## Prerequisites

- Apple Silicon Mac, 32 GB RAM or more recommended (24 GiB goes to the VM).
- Colima, Docker CLI and Docker Compose in `~/.local/bin` (the Makefile adds this to PATH), `make`, `jq`, `yq`, `python3`.
- Bindplane CLI installed with a working profile (`bindplane get configurations` works). Profile name is `BINDPLANE_PROFILE`, default `default`.
- A Bindplane Cloud project. This lab uses a shared project, see the `bdl-` rule below. Progressive rollouts need an Enterprise project.
- OpAMP endpoint and secret key: Bindplane UI, Collectors, Add collector, copy `--endpoint` and `--secret-key` from the install command into your local `.env`. Edit the file yourself, do not paste secrets into chats.
- Optional: Dynatrace environment ID and API token (`DT_ENV_ID`, `DT_API_TOKEN`).

## Quick start: get started in 7 steps

Plan about **45 minutes** the first time (most of it is image pulls, roughly 5 GB, and the Colima VM boot). A repeat start takes a few minutes.

### 1. Copy it to your machine

```
gh auth login                                              # once, if you have not used GitHub CLI before
gh repo clone sb19941910/bindplane-demo-lab ~/bindplane-demo-lab
cd ~/bindplane-demo-lab
```

The repository is private. You need read access to it. Without the GitHub CLI: `git clone https://github.com/sb19941910/bindplane-demo-lab.git`.

### 2. Install the tools (once)

```
brew install colima docker docker-compose make jq yq python3
colima version && docker --version && docker compose version
```

The Makefile also looks in `~/.local/bin`. Install the Bindplane CLI and create a profile for your project (see the Bindplane docs). Check it works:

```
bindplane get configurations        # must list configurations without an error
```

### 3. Create your local settings

```
make setup        # creates .env with random local passwords (mode 600), starts the Colima VM bdl-lab, runs doctor
$EDITOR .env      # fill in the values below
make doctor       # must end with: all required checks passed
```

| Variable | Where to get it | Needed for |
|---|---|---|
| `BINDPLANE_OPAMP_ENDPOINT`, `BINDPLANE_SECRET_KEY` | Bindplane UI, Collectors, Add collector, copy `--endpoint` and `--secret-key` from the install command | gateway and fleet (everything managed) |
| `DT_ENV_ID`, `DT_API_TOKEN` | Your Dynatrace environment; token scopes `logs.ingest`, `metrics.ingest`, `openTelemetryTrace.ingest` | Dynatrace destination (optional) |

Edit `.env` yourself and never paste its values into chats or tickets. The file is git-ignored.

### 4. Ramp it up

Start small and add pieces. Each step is safe to repeat.

| Step | Commands | What you get | RAM (approx.) |
|---|---|---|---|
| A. Core | `make gen-build` then `make up` | Elasticsearch, Kibana, the Gateway (load balancer + 2 gateway collectors) and four generators | 6 GB (measured 3.7 GB incl. 10 fleet collectors and S3) |
| B. Pipeline | `make elastic-apply` then `make pipeline-apply` | Bindplane destination, config `bdl-gateway` and the Gateway resource `bdl-gateway`, rollout to both gateway collectors | |
| C. Archive | `make up PROFILES="storage"` then `make archive-apply` | SeaweedFS S3 and the `bdl-dest-s3` destination | +0.5 GB |
| D. SIEM | `make up PROFILES="splunk"` then `make splunk-apply` | Splunk Enterprise (emulated amd64, optional) | +4 GB |
| E. Dynatrace | `make dt-apply` | Dynatrace destination (needs `DT_*`) | none |
| F. Route to all | `make pipeline-apply DESTS=elasticsearch,splunk,s3,dynatrace` | One pipeline fanning out to every destination you enabled | |
| G. Fleet | `make fleet-apply && make fleet-up N=5` | 5 Edge Fleets with one collector each (`N=10` for the expansion demo); `make gateway-status` shows the Gateway | +0.3 GB for 5, +0.6 GB for 10 (measured 52 to 76 MiB each); gateway collectors about 115 MiB each, load balancer 3 MiB |

Only enable what you will show. Do not run Splunk together with the full fleet on a 32 GB Mac.

### 5. Check that it works

```
make status                          # containers healthy, Colima resources
make elastic-verify                  # documents arriving in Elasticsearch
make pipeline-measure SECS=60        # measured events in and out, percent reduction
```

- Kibana: http://127.0.0.1:5601 (user `elastic`, password in `.env`).
- Bindplane UI, Gateways: `bdl-gateway` with two connected collectors. Edge Fleets: five `bdl-fleet-*` fleets, each with its members once `make fleet-up` ran.
- Optional: `make splunk-verify`, `make s3-inspect`.

### 6. Pick a customer story

```
make scenario-list                   # base, manufacturing, retail, financial-services, enterprise-it, admiral-siem
make scenario-use S=financial-services
make scenario-up                     # generators and overlays for that scenario
```

Every scenario folder has a README with the customer problem, architecture, startup, walkthrough and cleanup. For a new customer, use Claude Code (see "Working with Claude Code").

### 7. Stop and clean up

```
make scenario-down        # only this scenario's generators
make fleet-down           # fleet collectors
make down                 # all lab containers, keeps data volumes
make colima-down          # stop the VM (frees 24 GiB)
```

More in "Cleanup" below. `make reset CONFIRM=yes` destroys the lab's containers and volumes.

## What to show in the demo

<p align="center"><img src="docs/images/demo-flow.svg" alt="Five demo beats: fleet, reduce, route, archive, rehydrate, with problem, commands and value for each" width="100%"></p>

**Before the customer joins (30 minutes ahead):**

1. `make doctor` and `make status`: everything healthy.
2. `make pipeline-measure SECS=60` once so the dashboards have numbers.
3. Open these tabs: Bindplane UI (Collectors and the `bdl-gateway` config), Kibana, Splunk (if used) at http://127.0.0.1:8000, Dynatrace.
4. Rehearse the beat you are least sure about. Keep a terminal in the repo root.

| Beat | You say (customer problem) | You show | Commands | Expected result |
|---|---|---|---|---|
| 1 Fleet | "How do you manage hundreds of collectors?" | Edge Fleets page (members, one config per fleet), a rollout per fleet, one collector moved between fleets, Gateways page, one gateway collector stopped while data keeps flowing | `make demo-fleet`, or `make fleet-up N=5`, `fleet-move TARGET=fleet-2 GROUP=security`, `fleet-scale COLLECTORS=10`, `fleet-failure TARGET=...`, `gateway-stop TARGET=gateway-1` | Fleet membership changes the config at once; a stopped collector goes disconnected and returns with the same identity; the Gateway stays up on its second collector |
| 2 Reduce | "Noisy logs drive our SIEM bill." | The pipeline and its processors, the measurement | `make pipeline-measure SECS=60`, `make pipeline-live-reduce-on`, measure again | Fewer events out than in, with real counts. No invented savings |
| 3 Route | "Each tool needs its own copy." | Same event in Kibana, Splunk and Dynatrace | `make pipeline-apply DESTS=elasticsearch,splunk,s3,dynatrace` | One source, several destinations, different filtering per destination |
| 4 Archive | "Keep everything, search what matters." | Objects in S3, valid OTLP JSON | `make demo-archive`, `make s3-inspect` | gzip OTLP JSON objects partitioned by time |
| 5 Rehydrate | "Investigate an incident from days ago." | Stop generators, replay a time window into Splunk or Dynatrace | `make gen-down`, `make demo-rehydrate START=... END=...` | Original timestamps preserved. The window filters on archive time |

Faults make the story vivid: `make fault-security-incident`, `make fault-high-volume`, `make fault-off`.

**Be honest about the limits** (they come up): Splunk runs emulated and is not vendor-supported, rollback and progressive rollouts are done in the UI, the rehydration time filter uses archive time, and Elasticsearch receives logs only. The status table below says what is tested and what is not.

For a tailored script (10, 15, 20 or 30 minutes, adapted to the audience), run `/bdl-08-create-demo-script`. Per-demo run-of-show with the exact Bindplane screens: `docs/demos/`.

## Make interface

`make help` lists every target. Targets that exist today:

| Area | Targets |
|---|---|
| Lifecycle | `setup`, `env`, `colima-up`, `colima-down`, `up`, `up-core`, `down`, `reset`, `status`, `ps`, `logs S=<service>`, `doctor`, `ensure-network` |
| Pipeline | `pipeline-check`, `pipeline-build`, `pipeline-apply [DESTS=elasticsearch,s3 OVERLAY=file]`, `pipeline-status`, `pipeline-measure SECS=`, `pipeline-live-reduce-on/off`, `pipeline-live-drop-debug`, `pipeline-live-keep-debug`, `pipeline-live-sample R=`, `pipeline-live-undo` |
| Generators and faults | `gen-build`, `gen-up`, `gen-down`, `gen-status`, `gen-logs`, `gen-stats`, `gen-profile P=`, `fault-app-failure`, `fault-infra-incident`, `fault-security-incident`, `fault-high-volume`, `fault-bruteforce`, `fault-portscan`, `fault-auditclear`, `fault-off` |
| Destinations | `elastic-up/down/apply/verify`, `splunk-up/down/apply/verify`, `dt-apply`, `dt-verify`, `dt-down`, `dest-render` |
| Storage and rehydration | `s3-up`, `s3-down`, `s3-inspect`, `archive-apply`, `archive-status`, `rehydrate-apply START= END= [DEST=]`, `rehydrate-up`, `rehydrate-down`, `rehydrate-standalone START= END=`, `demo-archive`, `demo-rehydrate` |
| Fleet | `fleet-gen`, `fleet-apply`, `fleet-up N=`, `fleet-status`, `fleet-scale COLLECTORS=`, `fleet-failure TARGET=`, `fleet-recover TARGET=`, `fleet-down`, `fleet-rollout GROUP= VARIANT=`, `fleet-rollback GROUP=`, `fleet-history GROUP=`, `fleet-break`, `fleet-heal`, `fleet-prune CONFIRM=yes`, `fleet-move TARGET= GROUP=`, `fleet-unfleet TARGET=`, `fleet-migrate`, `fleet-unapply CONFIRM=yes`, `gateway-status`, `gateway-stop/-start TARGET=gateway-1`, `demo-fleet` |
| Customer scenarios | `scenario-list`, `scenario-use S=<name>`, `scenario-check S=<name>`, `scenario-check-all`, `scenario-status`, `scenario-up`, `scenario-down`, `scenario-clean`, `scenario-pipeline-check`, `scenario-pipeline-apply` (scenarios: base, admiral-siem, manufacturing, retail, financial-services, enterprise-it; each README states its own TESTED/NOT-TESTED tags) |

Rules: always go through `make` (it sets the Docker context `colima-bdl-lab`, the compose project `bdl` and a lock against concurrent compose runs).

## Capability status

TESTED = run on this lab with evidence in `docs/demos/*.md`. AUTHORED, NOT TESTED = files exist and parse, but were never run end to end (pass 2 retired most of these against the real Bindplane SaaS). UNSUPPORTED = not available in the product or CLI.

| Capability | Status | Notes |
|---|---|---|
| Colima profile `bdl-lab`, network `bdl-net`, doctor, lock | TESTED | `scripts/` |
| Elasticsearch + Kibana stack, ILM, data views | TESTED | `docs/demos/multi-destination.md` |
| `bindplane apply` of `bdl-dest-elasticsearch`, `bdl-gateway` (versions, rollout status Stable, no agents attached) | TESTED | Server accepted the resources |
| Generators and fault profiles, measurement | TESTED | Live on the managed gateway: noise filter + 50% sampling 68.2 percent logs reduction, none 0.1, DEBUG drop only 13.1 (`docs/validation/report.md`, Pass 2) |
| Bindplane Gateway `bdl-gateway` (2 collectors behind an nginx load balancer) | TESTED | `bindplane get gateways` lists it, both members Connected on `bdl-gateway:14`, LB spreads connections, one collector stopped and data kept flowing (2026-12-08). The Gateway collector role of the config cannot be set in YAML (see limitations) |
| Five Edge Fleets (`kind: Fleet`, label `fleet=`) with 10 collectors | TESTED | `bindplane get fleets` lists 5 fleets with members; a new collector joins by label alone; move between fleets by label change (2026-12-08) |
| Fleet rollouts (`make fleet-*`) | TESTED | rollout per fleet, scale 5 to 10, failure/recover, break/heal (rollout Error), rollback (CLI re-apply), prune. Progressive rollout NOT TESTED (UI only) |
| Splunk Enterprise HEC on Rosetta | TESTED (HEC and via managed gateway; syslog/HTTP sources only) | Vendor-unsupported emulation |
| Dynatrace destination (`dynatrace_otlp`) | TESTED | logs, metrics, spans verified by DQL (Traces added in pass 2) |
| S3 write (agent `awss3` exporter to SeaweedFS) | TESTED | 3 objects, valid OTLP JSON |
| Bindplane destination `bdl-dest-s3` | TESTED | gateway wrote valid OTLP JSON objects through it |
| Native rehydration receiver against SeaweedFS (standalone) | TESTED | `AWS_ENDPOINT_URL_S3` plus alias `<bucket>.s3`, original timestamps kept, checkpoint prevents duplicates (`make rehydrate-standalone` is checkpointed; `FORCE=1` replays on purpose) |
| Managed rehydration (`bdl-rehydrate`, `rehydrator` via OpAMP) | TESTED with caveats | into Splunk, original timestamps kept; last partition replays after restart (duplicates); `rehydrate-apply` needs a manual rollout |
| Rehydration source custom endpoint parameter | UNSUPPORTED | Only the SDK env var workaround, see limitations |
| `aws_s3_event_v2` source with SeaweedFS | UNSUPPORTED | Needs SQS |
| Rehydration of `otlp_proto`, `body`, `sumo_ic` objects | UNSUPPORTED (docs) | Only OTLP JSON |
| Progressive rollouts via CLI | UNSUPPORTED | UI only, Enterprise |
| Rollback via CLI | UNSUPPORTED | UI "Roll forward to this version"; `make fleet-rollback` re-applies known-good YAML as a new version (NOT TESTED) |
| `bindplane get configurations X --history` | UNSUPPORTED | Use `get rollouts <cfg> --history` or the UI |
| Customer scenarios | TESTED offline per scenario README; `financial-services` also TESTED live (Elasticsearch, Splunk, Dynatrace); other scenarios live NOT TESTED |

## Resource notes

- Colima profile `bdl-lab`: 24 GiB RAM, 8 CPU (32 GiB if you run Splunk with a fleet of 20). Limits: Elasticsearch 3 GB, Kibana 1 GB, Splunk 4 GB (emulated), SeaweedFS 0.5 GB, Gateway 2 x 512 MB collectors + 64 MB load balancer, each fleet collector 256 MB, generators 64 MB each. Worst case about 13.4 GB.
- The older Colima profile `dynatrace-lab` (k3d) can run at the same time but both VMs compete for host RAM. With both running, memory pressure and swap are real, see `docs/troubleshooting/README.md`. Stop `dynatrace-lab` only if you own it and agree.
- Image pulls are large (Splunk 7.8 GB on disk, Elastic about 1.5 GB each). Pre-pull before a customer session.

## Known limitations

- Splunk Rosetta: Splunk publishes amd64 images only. The lab runs them emulated (Rosetta) which Splunk does not support. First start takes minutes, 1.5 min afterwards. Optional profile; fallback is a Splunk Cloud trial through the same `bdl-dest-splunk`.
- The rehydration source has no endpoint parameter. The lab sets the AWS SDK variable `AWS_ENDPOINT_URL_S3` on the `rehydrator` container and gives SeaweedFS the alias `<S3_BUCKET>.s3` because the receiver forces virtual-host addressing. Works on `bdl-net` only. Real AWS S3 is the fallback.
- Rehydration time filter is the archive partition time (when the batch was exported, minute granularity, inclusive end), not the record timestamp. Original record timestamps are preserved in the output.
- Rollback is a UI feature: History, "Roll forward to this version" creates a new version with the old content.
- Progressive rollouts (stages by label) are Enterprise and UI only. Standard rollouts work from the CLI.
- Metrics do not reach Elasticsearch (the legacy `elasticsearch` type carries logs and traces). Metrics go to S3 and Dynatrace.
- Gateway and Edge Fleets: the Collector Role (Edge or Gateway) of a Configuration has no field in the YAML schema (the server rejects unknown `spec` keys), so `bdl-gateway` cannot be marked as a Gateway-role config from the CLI. The server accepts it as the Gateway's configuration and both collectors run it; check the role badge on the Gateway page in the UI and set it there if you want it shown. The load balancer is a lab nginx, not a Bindplane component. An existing collector keeps the labels it first registered with (OPAMP_LABELS only bootstraps a new identity): after upgrading an old lab run `make fleet-migrate`.
- Collectors need real network access to Bindplane Cloud for OpAMP. No OpAMP key means no managed gateway or fleet; only the standalone tests run.

## Shared Bindplane project: the `bdl-` rule

The Bindplane project is shared with other SEs. This repo only creates, edits, rolls out or deletes resources whose name starts with `bdl-` (configurations `bdl-gateway`, `bdl-fleet-<group>`, `bdl-rehydrate`; destinations `bdl-dest-<type>`) and carries the label `lab=bindplane-demo-lab`. Never run an unscoped `bindplane delete`, never touch other names, and never run `docker compose down` without the project and profile discipline in the Makefile.

## Cleanup

```
make fleet-down            # fleet containers only (identity volumes kept)
make gen-down              # generators only
make rehydrate-down        # rehydrator only
make down                  # stop the bdl stack, keep volumes
make reset CONFIRM=yes     # DESTROY the bdl project: containers, volumes, network
make colima-down           # stop only the bdl-lab VM
```
Bindplane-side resources (`bdl-*`) are deleted by name in the UI or with `bindplane delete <kind> <bdl-name>`, one at a time.

## Working with Claude Code

Prompts for the customer workflow are in `claude/prompts/` (01 analyze customer to 10 reset environment) and are available as slash commands in `.claude/commands/` (`/bdl-01-analyze-customer` and so on). Templates: `claude/templates/`. Guides: `docs/customization/README.md`, `docs/troubleshooting/README.md`. Repo conventions and safety rules: `CLAUDE.md`.

## Layout

<p align="center"><img src="docs/images/layout.svg" alt="Repository layout: infrastructure, configurations, scenarios, make, claude, docs, tests and local-only files" width="100%"></p>

```
infrastructure/{colima,compose,collectors,generators,storage,destinations}/
configurations/{pipelines,fleet,destinations,archiving,rehydration}/
scenarios/<name>/      customer overlays (scenario.env, generators.yml, pipeline.overlay.py, fleet.overlay.yml, README.md)
scripts/ Makefile make/*.mk
claude/{prompts,templates,ci}/  .claude/{agents,commands}/
docs/{architecture,assessment,demos,customization,troubleshooting,validation,images}/
tests/
```

## CI

`.github/workflows/ci.yml` runs yamllint, `docker compose config` for all profiles with a dummy env, shellcheck, Python compile, a secret scan, doc section checks and a prompt completeness check. The same checks run locally with `claude/ci/run-all.sh`.
