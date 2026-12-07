# 09 Validate a demo

Prove the demo works, or report precisely what does not. Run every step of the script in order and record evidence. Do not fix problems silently: report them, fix only files you own, and ask the owner otherwise.

## Input
The scenario name and the script (or the base demo).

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
1. Static checks: `make pipeline-check`, `make scenario-check-all`, `claude/ci/run-all.sh` (yamllint when installed, compose config for all profiles, shellcheck, python compile, secret scan, docs, prompts), `make doctor`.
2. State check: `make status`; confirm Colima profile `bdl-lab`, project `bdl` containers only, memory headroom (host should keep at least 16 GB reclaimable; if not, stop optional profiles first).
3. Run the demo script steps in order, with the exact make commands. After each, capture the observable: container state, `make fleet-status`, `make pipeline-status`, `make pipeline-measure SECS=60` numbers, `make elastic-verify`, `make splunk-verify`, `make dt-verify`, `make s3-inspect`, rehydration counts. Record the Bindplane screen to check manually (Collectors, Configurations, Rollout, History) because the CLI cannot show the UI.
4. Table of results per step: expected, observed, status TESTED, AUTHORED NOT TESTED (not run because a prerequisite is missing, name it) or FAILED with the log excerpt (`make logs S=<service>`; never paste secrets).
5. Check safety: only `bdl-*` resources were created (`bindplane get configurations` filtered to bdl-), no change outside the bdl compose project, no secret in any generated or committed file (`claude/ci/secret-scan.sh`).
6. Timing: note how long startup took and how long each demo step takes, compare with the time box in the script.

## Deliverables
A validation record appended to the scenario README (or `docs/demos/<name>-validation.md`) with date, commands, table, failures, and a go or no-go statement for the customer session.

## Startup
Start only what the demo needs. Check state first with `make status` and `make doctor`. Core: `make up`. Optional profiles: `make up PROFILES="storage"` for S3, `make up PROFILES="splunk"` for Splunk (4 GB, emulated amd64, not together with a fleet of more than 10), `make fleet-apply && make fleet-up N=5` for the fleet. Collectors need `BINDPLANE_OPAMP_ENDPOINT` and `BINDPLANE_SECRET_KEY` in `.env`; if `make doctor` warns they are empty, tell the user how to fill them (Bindplane UI, Collectors, Add collector, copy endpoint and secret key into `.env` themselves) and mark everything that needs a connected collector AUTHORED NOT TESTED.

## Cleanup
Scoped cleanup only: `make fleet-down`, `make gen-down`, `make rehydrate-down`, `make elastic-down`, `make splunk-down`, `make s3-down`, or `make down` (stops the bdl stack, keeps volumes). Full wipe of the local project is prompt 10 (`make reset`, needs explicit user confirmation). Remove Bindplane resources only by exact `bdl-` name.
