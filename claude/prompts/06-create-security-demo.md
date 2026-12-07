# 06 Create a security demo (SIEM optimization)

Build the story: the SIEM receives only security-relevant data (cost and noise reduced), the complete raw data is archived cheaply in S3, and an investigation can rehydrate the archive.

## Input
The SIEM (Splunk by default), what counts as security-relevant for this customer (auth, firewall, audit, OT access), compliance retention needs, and the volume the customer talks about.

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
1. Reuse: generator `gen-security` and `gen-network` already produce auth, syslog and firewall-like events; faults `make fault-bruteforce`, `make fault-portscan`, `make fault-auditclear`, `make fault-security-incident` exist. Read `configurations/pipelines/overlays/example.py` for per-destination processors.
2. Define in the scenario overlay: a route that sends security-classified events (and everything at WARN or above from security sources) to `bdl-dest-splunk`, applies masking of PII where the customer requires it, and sends the full unfiltered stream to `bdl-dest-s3` (marshaler `otlp_json` only, otherwise it cannot be rehydrated).
3. Bring up `PROFILES="storage splunk"` (Splunk is vendor-unsupported emulation; tag it) and apply: `make splunk-apply`, `make archive-apply`, `make pipeline-apply DESTS=elasticsearch,splunk,s3 OVERLAY=<overlay>`.
4. Baseline versus optimized: `make pipeline-live-reduce-off`, `make pipeline-measure SECS=60`, `make pipeline-live-reduce-on`, `make pipeline-measure SECS=60`. Quote only the measured percentage and state the measurement basis (events and bytes, logs only, estimate for raw bytes).
5. Incident: `make fault-security-incident`; show the events reach Splunk (`make splunk-verify`) and that S3 holds everything (`make s3-inspect`).
6. Investigation: continue with prompt 07 to rehydrate the window into Splunk.
7. Honest limits to state in the script: Splunk runs emulated, rehydration filter is the archive partition time, destination to S3 and managed rehydration are AUTHORED NOT TESTED until an OpAMP key was used.

## Deliverables
Overlay changes, security section in the scenario README, measured reduction numbers with the command output, list of tags.

## Startup
Start only what the demo needs. Check state first with `make status` and `make doctor`. Core: `make up`. Optional profiles: `make up PROFILES="storage"` for S3, `make up PROFILES="splunk"` for Splunk (4 GB, emulated amd64, not together with a fleet of more than 10), `make fleet-apply && make fleet-up N=5` for the fleet. Collectors need `BINDPLANE_OPAMP_ENDPOINT` and `BINDPLANE_SECRET_KEY` in `.env`; if `make doctor` warns they are empty, tell the user how to fill them (Bindplane UI, Collectors, Add collector, copy endpoint and secret key into `.env` themselves) and mark everything that needs a connected collector AUTHORED NOT TESTED.

## Cleanup
Scoped cleanup only: `make fleet-down`, `make gen-down`, `make rehydrate-down`, `make elastic-down`, `make splunk-down`, `make s3-down`, or `make down` (stops the bdl stack, keeps volumes). Full wipe of the local project is prompt 10 (`make reset`, needs explicit user confirmation). Remove Bindplane resources only by exact `bdl-` name. `make fault-off` ends the incident profile.
