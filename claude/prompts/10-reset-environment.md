# 10 Reset the environment (scoped, safe)

Return the lab to a known state between demos or before handover. Always the narrowest reset that solves the problem. Destructive steps need explicit user confirmation each time.

## Input
The reset level the user wants: demo data only, scenario back to base, stack down, or full wipe of project bdl.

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
1. Show state first: `make status`, `make ps`. Confirm the Docker context is `colima-bdl-lab` and no `dynatrace-lab` resources are involved.
2. Level 1, demo data only: `make fault-off`, `make scenario-down` (only the scenario's generators), `make gen-down`, `make pipeline-live-undo`, `make fleet-down`, `make rehydrate-down`. Keeps volumes, Elasticsearch data and S3 archive.
3. Level 2, scenario to base: `make scenario-clean` (removes scenario containers and generated files, resets SCENARIO=base), then `make pipeline-apply` to restore the base gateway configuration. Bindplane resources of the scenario remain; list them by name and ask before deleting any, one by one, only `bdl-` names.
4. Level 3, stack down: `make down` (stops, keeps volumes). Optional: `make colima-down` stops only the bdl-lab VM.
5. Level 4, full wipe: tell the user exactly what is destroyed (containers, volumes including Elasticsearch data, S3 archive, fleet identity, network `bdl-net`), wait for an explicit yes, then run `make reset CONFIRM=yes`. Afterwards `make fleet-prune CONFIRM=yes` removes only DISCONNECTED bdl-fleet collectors in Bindplane.
6. Never run `docker system prune`, `docker compose down` directly, `colima delete`, or anything against `dynatrace-lab` or `~/admiral-demo`.
7. Verify: `make status` shows no bdl containers for the chosen level; `make doctor` passes the checks that do not need a running profile.

## Deliverables
A short report of the level executed, commands with output summaries, what was kept, and the command to start again.

## Startup
To start again after a full wipe: `make setup`, fill the OpAMP values in `.env`, `make gen-build`, `make up`, and the apply targets from prompt 02.

## Cleanup
This prompt is the cleanup. Bindplane-side deletion is done by exact `bdl-` name only.
