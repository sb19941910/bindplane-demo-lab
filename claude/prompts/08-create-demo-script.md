# 08 Create customer-facing Tell-Show-Tell demo scripts (10, 15, 20, 30 minutes)

Generate a presenter script for the chosen length. Each step follows Tell (name the customer's challenge and the point), Show (do it live), Tell (what was observed and why it matters). It must be about this customer, not a product tour.

## Input
The scenario name or brief, the audience (executive, architect, engineer, SOC), the length (10, 15, 20 or 30 minutes; if the user does not say, produce all four), and the language of the customer.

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
1. Read `scenarios/<scenario-name>/README.md`, the brief in `docs/demos/briefs/`, `docs/demos/*.md` for the exact commands and screens, and `claude/templates/demo-script.md` for the structure. Use only commands that exist in `make help` and only claims you can tag.
2. Choose the steps by customer challenge, not by feature list. Time budget guide: 10 minutes = 3 steps (problem framing 1 minute, two proofs, 1 minute close). 15 minutes = 4 steps. 20 minutes = 5 to 6 steps including one live failure or incident. 30 minutes = 7 to 8 steps with a deep dive (rollout and recovery, or rehydration) and questions buffer. Always reserve 1 minute opening and 1 to 2 minutes for the close and next step.
3. Adapt depth: executives get business outcome, cost and risk with one screen per step and no commands on screen; architects get data flow, planes (management versus data), failure behavior and limits; engineers get the config, the OTTL or processor, the commands and the rollout details; SOC audiences get the detection story, what the SIEM receives, and the investigation path.
4. For every step write: customer challenge (in their words), what to explain (2 or 3 sentences), what to show (exact clicks), commands (exact make targets), Bindplane screens (Collectors, Configurations, Rollout, History, Destinations, Pipeline view), expected observations (numbers or visible states, tagged TESTED only if measured), customer value, time box, and the fallback if something fails (for example the standalone rehydration run, or a screenshot).
5. Always state the architecture sentence correctly: Bindplane Cloud manages configuration; telemetry flows directly from the collectors to the destinations.
6. Include a pre-demo checklist (start commands with expected readiness, accounts, browser tabs), a reset between runs (prompt 10 scoped part), and an honest limitations box (what was not run end to end).
7. Write the ten-minute version as a strict subset of the longer scripts so the presenter can cut live.

## Deliverables
`docs/demos/scripts/<scenario-name>-<minutes>min.md` for each requested length, same structure as the template, in the customer language requested.

## Startup
Pre-demo startup is part of every script (see the checklist). Start 30 minutes before the session, run the validation of prompt 09, then keep generators running.

## Cleanup
Post-demo: the scoped cleanup in the script's last section (`make gen-down`, `make fleet-down`, `make down` as relevant).
