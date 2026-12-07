# 03 Add a data source

Add a telemetry source (for example a PLC or OT syslog feed, Windows event logs, a Kafka topic, a REST or HTTP feed, Prometheus scrape) either to the shared base or to one scenario.

## Input
The source type and the customer-facing reason. Decide with the user, or from the brief, whether the source is generic (base, reusable for all demos) or customer-specific (scenario overlay).

## Ground rules (apply to every step)
- Work in the repository root of the Bindplane Demo Lab. Read `CLAUDE.md`, `README.md` (capability status table) and `docs/architecture/target-state.md` first.
- Inspect before you create: run `make help`, list `scenarios/`, `configurations/` and `docs/demos/`, and reuse what exists. Do not duplicate a source, destination, processor or generator that the base already provides.
- Preserve shared infrastructure: never change files under `scripts/`, `infrastructure/compose/` or `Makefile` for a single customer, never run a global `down` or `reset` unless prompt 10 tells you to, never touch `~/admiral-demo` or the Colima profile `dynatrace-lab`.
- Customer-specific content goes into a scenario overlay under `scenarios/<scenario-name>/` (scenario.env, generators.yml, pipeline overlay, README.md). Base files never contain customer names.
- Bindplane project is shared: only create or change resources named `bdl-*` with label `lab=bindplane-demo-lab`.
- Never read or print values from `.env`, `.secrets/` or `.build/`. New variables are added to `.env.example` without secret defaults.
- Use make targets only. Document only targets that exist in `make help`. Tag every claim TESTED (you ran it and saw the output), AUTHORED NOT TESTED, or UNSUPPORTED. No success claim without the command and its output.
- If a required capability is UNSUPPORTED or not available (for example progressive rollouts via CLI, rehydration endpoint parameter, Splunk on arm64 without emulation), say so and give the documented workaround.

## Steps
1. Check what exists: `grep -rn` the source name in `configurations/pipelines/`, `infrastructure/generators/gen.py`, `infrastructure/compose/generators.yml` and `scenarios/`. Reuse an existing source if it fits.
2. Verify the Bindplane type: `bindplane get source-types -o yaml` and read the parameters of the candidate type. Use only parameters that exist. If the type does not exist, mark UNSUPPORTED and propose an OTel-native alternative that Bindplane supports (for example `otlp`, `syslog`, `tcplog`, `http`).
3. If the lab needs data for the source, extend the generator: add a `SOURCE` to `infrastructure/generators/gen.py` (deterministic through `SEED`, rate through `EPS_*`) or, for a scenario, add a `gen-<scenario>-<source>` service (compose profile `scenario`) in the scenario's `generators.yml` using the existing `bdl-gen:1` image. Keep memory at 64 MB.
4. Wire the source into the gateway pipeline: base library (`bdlpipe`) for generic sources, scenario overlay for customer sources. Add a parse step at the `post-parse` insert point and normalize fields (`service.name`, `host.name`, `severity`, `customer` from `${CUSTOMER}`).
5. If the gateway needs a new host port, do not edit compose yourself: write the request in `docs/architecture/env-requests.md` and tell the user which agent or owner must change `infrastructure/compose/collectors.yml`. Prefer sources that already have a port (OTLP 4317/4318, syslog 5514/5515, HTTP 8081).
6. Validate: `make pipeline-check`, `make pipeline-apply`, `make gen-up`, `make gen-stats`, then count events at the destination (`make elastic-verify ARGS="--min 100"`) and compare with `make pipeline-measure SECS=60`.

## Deliverables
Source configuration in the right place (base or scenario), generator change if needed, a short section in `docs/demos/pipelines.md` request (or the scenario README) with status tags, and a validation record.

## Startup
Start only what the demo needs. Check state first with `make status` and `make doctor`. Core: `make up`. Optional profiles: `make up PROFILES="storage"` for S3, `make up PROFILES="splunk"` for Splunk (4 GB, emulated amd64, not together with a fleet of more than 10), `make fleet-apply && make fleet-up N=5` for the fleet. Collectors need `BINDPLANE_OPAMP_ENDPOINT` and `BINDPLANE_SECRET_KEY` in `.env`; if `make doctor` warns they are empty, tell the user how to fill them (Bindplane UI, Collectors, Add collector, copy endpoint and secret key into `.env` themselves) and mark everything that needs a connected collector AUTHORED NOT TESTED.

## Cleanup
Scoped cleanup only: `make fleet-down`, `make gen-down`, `make rehydrate-down`, `make elastic-down`, `make splunk-down`, `make s3-down`, or `make down` (stops the bdl stack, keeps volumes). Full wipe of the local project is prompt 10 (`make reset`, needs explicit user confirmation). Remove Bindplane resources only by exact `bdl-` name.
