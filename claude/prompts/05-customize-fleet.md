# 05 Customize the fleet (groups, labels, sizes, rollouts)

Adapt fleet management to the customer topology: how many collectors, which groups, which processing per group, and which rollout and recovery stories to show.

## Input
The customer topology (sites, environments, roles such as production, development, security, remote) and the number of collectors to show.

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
1. Read `docs/demos/fleet-management.md` and `configurations/fleet/`. The base has five groups (production, development, security, infrastructure, remote), up to 20 collectors, labels `configuration`, `lab`, `scenario`, `group`.
2. Map the customer sites to groups. Prefer reusing the five groups and expressing sites through collector names or an extra label in the scenario overlay. Add a new group only when processing differs; then add `configurations/fleet/bdl-fleet-<group>.yaml` (name starts with `bdl-fleet-`, label `lab=bindplane-demo-lab`) and regenerate with `make fleet-gen`.
3. Size the fleet for the VM: each collector is 256 MB. 10 collectors fit the 24 GiB profile, 20 need the 32 GiB sizing without Splunk. Do not promise 15 real sites if resources do not allow it; show 5 to 10 and state how the rest scales (`make fleet-scale COLLECTORS=<n>`).
4. Apply and start: `make fleet-apply`, `make fleet-up N=<n>`, check `make fleet-status` (shows only bdl-fleet collectors).
5. Choose the rollout story. Standard rollout works through CLI: `make fleet-rollout GROUP=production VARIANT=v2 ROLLOUT_FLAGS="--initial 1 --multiplier 2 --max-errors 1"`. Progressive rollout (stages by label) is Enterprise and UI only: show it in the Bindplane UI, do not script it, and tag UNSUPPORTED via CLI. Recovery: `make fleet-break` then `make fleet-heal`, or in the UI History, Roll forward to this version. Rollback is a UI feature; `make fleet-rollback` re-applies known-good YAML as a new version (AUTHORED NOT TESTED).
6. Failure story: `make fleet-failure TARGET=remote`, `make fleet-recover TARGET=remote`. Identity is kept by the volume, no duplicate collector appears.
7. Validate with the Bindplane Collectors page and `make fleet-status`; record observations.

## Deliverables
Fleet group configs or scenario overlay changes, a fleet section in the scenario README (groups, counts, rollout story, tags), commands used with output summaries.

## Startup
Start only what the demo needs. Check state first with `make status` and `make doctor`. Core: `make up`. Optional profiles: `make up PROFILES="storage"` for S3, `make up PROFILES="splunk"` for Splunk (4 GB, emulated amd64, not together with a fleet of more than 10), `make fleet-apply && make fleet-up N=5` for the fleet. Collectors need `BINDPLANE_OPAMP_ENDPOINT` and `BINDPLANE_SECRET_KEY` in `.env`; if `make doctor` warns they are empty, tell the user how to fill them (Bindplane UI, Collectors, Add collector, copy endpoint and secret key into `.env` themselves) and mark everything that needs a connected collector AUTHORED NOT TESTED.

## Cleanup
`make fleet-down` removes the fleet containers and keeps identity volumes. `make fleet-prune CONFIRM=yes` deletes only DISCONNECTED `bdl-fleet` collectors from Bindplane. Never delete collectors that do not carry `lab=bindplane-demo-lab`.
