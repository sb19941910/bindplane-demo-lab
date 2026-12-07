# 01 Analyze a customer and map the request to lab capabilities

Turn a free-text customer description (call notes, RFP excerpt, email) into a structured demo brief that states which lab capabilities cover each need, which are only partially covered, and which are not supported. No files outside `docs/demos/briefs/` are changed.

## Input
The customer description pasted by the user. If it lacks the industry, scale (sites, collectors, events per second), current tools, target destinations, compliance constraints, audience roles or demo length, state your assumptions explicitly and list them as open questions at the end instead of inventing facts.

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
1. Read `README.md` capability status, `docs/demos/*.md`, `scenarios/` (existing scenarios and their READMEs) and `configurations/` to know what the lab can show today.
2. Extract from the description: industry and business context, scale and topology (sites, collector count, regions), telemetry types (logs, metrics, traces), current and target destinations, pains (cost, noise, compliance, outages, vendor lock-in), stakeholders and their level (executive, architect, engineer, SOC), constraints (air gap, data residency, PII), timeline and demo length.
3. Build a requirement table: need, customer wording, lab feature, files or make targets that cover it, status (TESTED, AUTHORED NOT TESTED, UNSUPPORTED), gap and workaround.
4. Map to existing scenarios. Recommend: reuse as is, extend an existing scenario by overlay, or create a new scenario. Name the scenario (lowercase, hyphenated, customer or industry based, for example `manufacturing-plants`).
5. Identify risks for the demo (needs Enterprise, needs OpAMP key, Splunk emulation, resource limits for the number of collectors the story implies) and the honest answer to each.
6. List the customer-facing value statements, each tied to something that can be shown (for example reduction percentage measured with `make pipeline-measure`).

## Deliverables
Write `docs/demos/briefs/<scenario-name>-brief.md` with: summary, assumptions and open questions, requirement table, recommended scenario approach, risk list, proposed demo storyline outline. Print the path and the three most important gaps.

## Startup
Nothing is started by this prompt. Read-only commands only (`make help`, `make status`, `make doctor`).

## Cleanup
Nothing to clean up. The brief is documentation and stays in the repo.
