# 04 Add a destination

Add a destination to the lab (a SIEM, an object store, an observability backend). Reuses the existing pattern of `bdl-dest-<type>`.

## Input
The destination type, how the customer authenticates, whether it can run locally (a container on `bdl-net`) or is SaaS, and which signals it receives.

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
1. Check existing destinations in `configurations/destinations/`, `configurations/archiving/` and `make help` (elastic, splunk, dt, s3 exist). If the customer wants one of them, only configure it (variables in `.env`, `BDL_DESTINATIONS`).
2. Verify the Bindplane type: `bindplane get destination-types -o yaml`, read parameters, supported signals and whether a custom endpoint exists. Mark UNSUPPORTED what is missing.
3. Author `configurations/destinations/bdl-dest-<type>.yaml` with `${VAR}` references only; the apply script expands them into `.build/destinations/` (mode 600). Add every new variable to `.env.example` without secret defaults.
4. If it can run locally, request a compose module through the infrastructure owner: write the requirement (image, ports bound to 127.0.0.1, memory limit, profile name, network `bdl-net`, volume `bdl_<service>-data`) into `docs/architecture/env-requests.md`. Do not edit `infrastructure/compose/` yourself unless you are the infrastructure owner.
5. Add `<type>-apply` and `<type>-verify` targets in `make/destinations.mk` if you own it, otherwise request them. Verification must prove ingest (count or search), not just that the config applied.
6. Attach the destination to `bdl-gateway`: `make pipeline-apply DESTS=elasticsearch,<type>`; add per-destination processors (reduce, mask, route by attribute) in an overlay.
7. Record status: apply TESTED only if the server accepted it and you saw the output; ingestion TESTED only if the verify target showed events. Otherwise AUTHORED NOT TESTED.

## Deliverables
Destination YAML, `.env.example` entries, make targets or written requests, an entry in `docs/demos/multi-destination.md` (request to its owner) or the scenario README, validation record.

## Startup
Start only what the demo needs. Check state first with `make status` and `make doctor`. Core: `make up`. Optional profiles: `make up PROFILES="storage"` for S3, `make up PROFILES="splunk"` for Splunk (4 GB, emulated amd64, not together with a fleet of more than 10), `make fleet-apply && make fleet-up N=5` for the fleet. Collectors need `BINDPLANE_OPAMP_ENDPOINT` and `BINDPLANE_SECRET_KEY` in `.env`; if `make doctor` warns they are empty, tell the user how to fill them (Bindplane UI, Collectors, Add collector, copy endpoint and secret key into `.env` themselves) and mark everything that needs a connected collector AUTHORED NOT TESTED.

## Cleanup
Scoped cleanup only: `make fleet-down`, `make gen-down`, `make rehydrate-down`, `make elastic-down`, `make splunk-down`, `make s3-down`, or `make down` (stops the bdl stack, keeps volumes). Full wipe of the local project is prompt 10 (`make reset`, needs explicit user confirmation). Remove Bindplane resources only by exact `bdl-` name.
