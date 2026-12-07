# Bindplane Demo Lab

A local, reproducible lab for demonstrating Bindplane (OpenTelemetry pipeline and fleet management) to customers. It runs on one Mac (Colima, Docker) and connects to Bindplane Cloud for management. It is built to be adapted per customer through scenario overlays, with Claude Code prompts that automate the adaptation.

## What it shows

- Central management of many collectors (labels, configuration per group, rollouts, version history).
- One gateway pipeline with filtering, sampling, PII redaction and routing to several destinations (Elasticsearch, Splunk, Dynatrace, S3).
- SIEM cost optimization: reduce the volume sent to the SIEM, keep the raw data cheaply in S3.
- Archive to S3 and native rehydration of a time window back into an analytics destination.

## Architecture

Two planes. They are separate on purpose.

```
MANAGEMENT PLANE (SaaS)                      Carries configuration and collector status only.
  Bindplane Cloud  <---- OpAMP (outbound from collectors) ----  every collector
  (configs, destinations, rollouts, history)        No telemetry data flows through Bindplane Cloud.

DATA PLANE (local, Colima profile bdl-lab, network bdl-net)
  generators --> gateway (bdl-gateway) --+--> Elasticsearch / Kibana   (local)
  fleet collectors (bdl-fleet-*) -------+--> Splunk HEC               (local, optional, emulated amd64)
                                         +--> S3 (SeaweedFS)           (local archive)
                                         +--> Dynatrace SaaS, OTLP     (optional, direct from the gateway)
  S3 --> rehydrator collector --> destination of choice
```

- Collectors pull their configuration from Bindplane Cloud over an outbound OpAMP connection and send telemetry directly to the destinations. Telemetry never passes through Bindplane Cloud.
- The management plane is reached only through the `bindplane` CLI or OpAMP. The data plane is managed only through Docker Compose via `make`.
- Data-plane containers hold only the OpAMP secret key, never Bindplane API keys.
- The full contract (names, ports, variables) is in `docs/architecture/target-state.md`.

## Prerequisites

- Apple Silicon Mac, 32 GB RAM or more recommended (24 GiB goes to the VM).
- Colima, Docker CLI and Docker Compose in `~/.local/bin` (the Makefile adds this to PATH), `make`, `jq`, `yq`, `python3`.
- Bindplane CLI installed with a working profile (`bindplane get configurations` works). Profile name is `BINDPLANE_PROFILE`, default `default`.
- A Bindplane Cloud project. This lab uses a shared project, see the `bdl-` rule below. Progressive rollouts need an Enterprise project.
- OpAMP endpoint and secret key: Bindplane UI, Collectors, Add collector, copy `--endpoint` and `--secret-key` from the install command into your local `.env`. Edit the file yourself, do not paste secrets into chats.
- Optional: Dynatrace environment ID and API token (`DT_ENV_ID`, `DT_API_TOKEN`).

## Quick start

```
make setup                 # creates .env with random local passwords (mode 600), starts Colima profile bdl-lab, runs doctor
$EDITOR .env               # set BINDPLANE_OPAMP_ENDPOINT and BINDPLANE_SECRET_KEY (and optionally DT_*)
make doctor                # all FAIL lines must be gone
make gen-build             # build the generator image once (compose uses pull_policy never)
make up                    # core stack: network, Elasticsearch, Kibana, gateway AND the four generators (they already send; no separate gen-up)
make elastic-apply         # Bindplane destination bdl-dest-elasticsearch
make pipeline-apply        # Bindplane config bdl-gateway + rollout
make pipeline-measure SECS=60
```

Kibana: http://127.0.0.1:5601 (user `elastic`, password in `.env`). Elasticsearch: http://127.0.0.1:9200.

Optional parts, selected with compose profiles:

```
make up PROFILES="storage"           # SeaweedFS S3 (archive and rehydration)
make up PROFILES="splunk"            # Splunk Enterprise, emulated amd64, 4 GB; not together with the full fleet
make fleet-apply && make fleet-up N=5   # fleet collectors
```

Stop and clean up: see "Cleanup" below.

## Make interface

`make help` lists every target. Targets that exist today:

| Area | Targets |
|---|---|
| Lifecycle | `setup`, `env`, `colima-up`, `colima-down`, `up`, `up-core`, `down`, `reset`, `status`, `ps`, `logs S=<service>`, `doctor`, `ensure-network` |
| Pipeline | `pipeline-check`, `pipeline-build`, `pipeline-apply [DESTS=elasticsearch,s3 OVERLAY=file]`, `pipeline-status`, `pipeline-measure SECS=`, `pipeline-live-reduce-on/off`, `pipeline-live-drop-debug`, `pipeline-live-keep-debug`, `pipeline-live-sample R=`, `pipeline-live-undo` |
| Generators and faults | `gen-build`, `gen-up`, `gen-down`, `gen-status`, `gen-logs`, `gen-stats`, `gen-profile P=`, `fault-app-failure`, `fault-infra-incident`, `fault-security-incident`, `fault-high-volume`, `fault-bruteforce`, `fault-portscan`, `fault-auditclear`, `fault-off` |
| Destinations | `elastic-up/down/apply/verify`, `splunk-up/down/apply/verify`, `dt-apply`, `dt-verify`, `dt-down`, `dest-render` |
| Storage and rehydration | `s3-up`, `s3-down`, `s3-inspect`, `archive-apply`, `archive-status`, `rehydrate-apply START= END= [DEST=]`, `rehydrate-up`, `rehydrate-down`, `rehydrate-standalone START= END=`, `demo-archive`, `demo-rehydrate` |
| Fleet | `fleet-gen`, `fleet-apply`, `fleet-up N=`, `fleet-status`, `fleet-scale COLLECTORS=`, `fleet-failure TARGET=`, `fleet-recover TARGET=`, `fleet-down`, `fleet-rollout GROUP= VARIANT=`, `fleet-rollback GROUP=`, `fleet-history GROUP=`, `fleet-break`, `fleet-heal`, `fleet-prune CONFIRM=yes`, `demo-fleet` |
| Customer scenarios | `scenario-list`, `scenario-use S=<name>`, `scenario-check S=<name>`, `scenario-check-all`, `scenario-status`, `scenario-up`, `scenario-down`, `scenario-clean`, `scenario-pipeline-check`, `scenario-pipeline-apply` (scenarios: base, admiral-siem, manufacturing, retail, financial-services, enterprise-it; each README states its own TESTED/NOT-TESTED tags) |

Rules: always go through `make` (it sets the Docker context `colima-bdl-lab`, the compose project `bdl` and a lock against concurrent compose runs).

## Capability status

TESTED = run on this lab with evidence in `docs/demos/*.md`. AUTHORED, NOT TESTED = files exist and parse, but were never run end to end (mostly because no Bindplane OpAMP key was configured yet). UNSUPPORTED = not available in the product or CLI.

| Capability | Status | Notes |
|---|---|---|
| Colima profile `bdl-lab`, network `bdl-net`, doctor, lock | TESTED | `scripts/` |
| Elasticsearch + Kibana stack, ILM, data views | TESTED | `docs/demos/multi-destination.md` |
| `bindplane apply` of `bdl-dest-elasticsearch`, `bdl-gateway` (versions, rollout status Stable, no agents attached) | TESTED | Server accepted the resources |
| Generators and fault profiles, measurement | TESTED | Reduction 51.0 percent measured with a stand-in collector (same agent image, standalone, same OTTL), not the managed gateway |
| Managed gateway and fleet connected through OpAMP | AUTHORED, NOT TESTED | Needs `BINDPLANE_OPAMP_ENDPOINT` and `BINDPLANE_SECRET_KEY` |
| Fleet configs, labels, standard rollouts (`make fleet-*`) | AUTHORED, NOT TESTED | Compose config and guards TESTED offline; CLI help verified |
| Splunk Enterprise HEC on Rosetta | TESTED (direct HEC ingest and search); via Bindplane collector NOT TESTED | Vendor-unsupported emulation |
| Dynatrace destination (`dynatrace_otlp`) | AUTHORED, NOT TESTED | Needs `DT_ENV_ID`, `DT_API_TOKEN`; ingestion was shown in the older admiral demo only |
| S3 write (agent `awss3` exporter to SeaweedFS) | TESTED | 3 objects, valid OTLP JSON |
| Bindplane destination `bdl-dest-s3` | AUTHORED, NOT TESTED in Bindplane | Alias makes path and virtual-host style work |
| Native rehydration receiver against SeaweedFS (standalone) | TESTED | `AWS_ENDPOINT_URL_S3` plus alias `<bucket>.s3`, original timestamps kept, checkpoint prevents duplicates (`make rehydrate-standalone` is checkpointed; `FORCE=1` replays on purpose) |
| Managed rehydration (`bdl-rehydrate`, `rehydrator` via OpAMP) | AUTHORED, NOT TESTED | Needs OpAMP key |
| Rehydration source custom endpoint parameter | UNSUPPORTED | Only the SDK env var workaround, see limitations |
| `aws_s3_event_v2` source with SeaweedFS | UNSUPPORTED | Needs SQS |
| Rehydration of `otlp_proto`, `body`, `sumo_ic` objects | UNSUPPORTED (docs) | Only OTLP JSON |
| Progressive rollouts via CLI | UNSUPPORTED | UI only, Enterprise |
| Rollback via CLI | UNSUPPORTED | UI "Roll forward to this version"; `make fleet-rollback` re-applies known-good YAML as a new version (NOT TESTED) |
| `bindplane get configurations X --history` | UNSUPPORTED | Use `get rollouts <cfg> --history` or the UI |
| Customer scenarios (offline: structure, compose config, pipeline build) | TESTED per scenario README (`make scenario-check`) | Live runs through Bindplane NOT TESTED |

## Resource notes

- Colima profile `bdl-lab`: 24 GiB RAM, 8 CPU (32 GiB if you run Splunk with a fleet of 20). Limits: Elasticsearch 3 GB, Kibana 1 GB, Splunk 4 GB (emulated), SeaweedFS 0.5 GB, gateway 1 GB, each fleet collector 256 MB, generators 64 MB each. Worst case about 13.4 GB.
- The older Colima profile `dynatrace-lab` (k3d) can run at the same time but both VMs compete for host RAM. With both running, memory pressure and swap are real, see `docs/troubleshooting/README.md`. Stop `dynatrace-lab` only if you own it and agree.
- Image pulls are large (Splunk 7.8 GB on disk, Elastic about 1.5 GB each). Pre-pull before a customer session.

## Known limitations

- Splunk Rosetta: Splunk publishes amd64 images only. The lab runs them emulated (Rosetta) which Splunk does not support. First start takes minutes, 1.5 min afterwards. Optional profile; fallback is a Splunk Cloud trial through the same `bdl-dest-splunk`.
- The rehydration source has no endpoint parameter. The lab sets the AWS SDK variable `AWS_ENDPOINT_URL_S3` on the `rehydrator` container and gives SeaweedFS the alias `<S3_BUCKET>.s3` because the receiver forces virtual-host addressing. Works on `bdl-net` only. Real AWS S3 is the fallback.
- Rehydration time filter is the archive partition time (when the batch was exported, minute granularity, inclusive end), not the record timestamp. Original record timestamps are preserved in the output.
- Rollback is a UI feature: History, "Roll forward to this version" creates a new version with the old content.
- Progressive rollouts (stages by label) are Enterprise and UI only. Standard rollouts work from the CLI.
- Metrics do not reach Elasticsearch (the legacy `elasticsearch` type carries logs and traces). Metrics go to S3 and Dynatrace.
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

```
infrastructure/{colima,compose,collectors,generators,storage,destinations}/
configurations/{pipelines,fleet,destinations,archiving,rehydration}/
scenarios/<name>/      customer overlays (scenario.env, generators.yml, pipeline.overlay.py, fleet.overlay.yml, README.md)
scripts/ Makefile make/*.mk
claude/{prompts,templates,ci}/  .claude/{agents,commands}/
docs/{architecture,assessment,demos,customization,troubleshooting}/
```

## CI

`.github/workflows/ci.yml` runs yamllint, `docker compose config` for all profiles with a dummy env, shellcheck, Python compile, a secret scan, doc section checks and a prompt completeness check. The same checks run locally with `claude/ci/run-all.sh`.
