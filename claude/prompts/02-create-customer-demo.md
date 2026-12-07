# 02 Create a customer demo (scenario overlay, validation, documentation)

End-to-end creation of a customer-specific demo as a scenario overlay on top of the shared base, then validation and documentation. Prompts 01, 03 to 09 are building blocks you call or follow when needed.

## Input
A customer request. Example that must work without further questions: a manufacturing customer with 15 factories that wants Dynatrace, Splunk and S3 as destinations, central management of all collectors, filtering of noisy logs, SIEM optimization (send only security-relevant data to Splunk, archive the rest in S3), rehydration of an incident window, and a 20-minute demo. If the user gives a different request, follow the same flow with its facts.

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
1. Analyze (prompt 01): produce the brief. For the sample request the brief maps like this: 15 factories to the fleet groups (use `FLEET_SIZE`/`fleet-scale`, up to 20 collectors; model factories as collector names or labels `site=factory-01..15` through the scenario's fleet overlay, and be explicit that the lab runs a representative 5 to 10 collectors, not 15 real sites, unless the VM was sized for 15), Dynatrace as destination `bdl-dest-dynatrace` (needs DT_ENV_ID and DT_API_TOKEN; otherwise AUTHORED NOT TESTED), Splunk as `bdl-dest-splunk` (emulated amd64 profile), S3 as `bdl-dest-s3` (SeaweedFS), central management as fleet labels, configuration per group and rollouts, filtering as noise filter and sampling processors, SIEM optimization as per-destination processors (security-relevant only to Splunk, full fidelity to S3 archive), rehydration as `bdl-rehydrate` for an incident window.
2. Choose the scenario name, for example `manufacturing-plants`. Run `make scenario-list` and read `scenarios/*/README.md`: scenarios `base`, `admiral-siem`, `manufacturing`, `retail`, `financial-services`, `enterprise-it` exist. `manufacturing` already covers plants, OT-style network telemetry, per-plant Dynatrace context and a fleet overlay (Dynatrace plus Elasticsearch, no Splunk or S3). Extend or copy it for a manufacturing request instead of starting from nothing; add the Splunk and S3 legs, the 15-site labels and the SIEM routes in the new overlay.
3. Create the overlay: copy `claude/templates/scenario/` (or the closest existing scenario directory) to `scenarios/<scenario-name>/`. Edit `scenario.env` (only allowed keys: EPS_*, SEED, CUSTOMER, GEN_PROFILE, FLEET_SIZE, BDL_DESTINATIONS, SITE_*, HOST_*, SAMPLE_DROP_RATIO; no credentials), `generators.yml` (extra `gen-<scenario>-*` services), `pipeline.overlay.py` (function `overlay(h)` returning processors at `post-parse`, `pre-route`, `dest:<type>`, and `route:bdl-src-<source>` lists of destination types), `fleet.overlay.yml` (site names and labels such as `site=factory-01`) and `README.md` (all twelve required sections plus a mermaid diagram, checked by `make scenario-check`).
4. Reuse components: before writing a processor look in `configurations/pipelines/bdlpipe/`, `configurations/pipelines/overlays/example.py` and the existing scenarios. For a missing source or destination follow prompt 03 or 04, not ad hoc edits to base files.
5. Validate offline: `make scenario-check S=<scenario-name>` (structure, env keys, compose config, pipeline build, README sections), `make scenario-use S=<scenario-name>`, `make scenario-pipeline-check`, and `claude/ci/compose-config.sh`. Fix findings in the scenario directory only.
6. Start and apply (see Startup): `make elastic-apply`, `make archive-apply`, `make splunk-apply`, `make dt-apply` as the destinations require, `make fleet-apply`, `make scenario-pipeline-apply`, then `make scenario-up`, and measure with `make pipeline-measure SECS=60`.
7. Security and archive story: switch to `make gen-profile P=security-incident` (or `make fault-security-incident`), confirm Splunk receives the reduced security stream (`make splunk-verify`) and S3 receives the archive (`make s3-inspect`).
8. Rehydration story (prompt 07): choose the window from `make s3-inspect` partition keys (UTC), run `make demo-rehydrate START=... END=... DEST=bdl-dest-splunk`, state that the filter is the archive partition time.
9. Demo script (prompt 08): generate the 20-minute Tell-Show-Tell script for the audience stated in the request; add the 10-minute cut if the user asks.
10. Validate the whole demo (prompt 09) and write the result into the scenario README with tags.

## Deliverables
- `scenarios/<scenario-name>/` with scenario.env, generators.yml, pipeline overlay, README.md.
- `docs/demos/scripts/<scenario-name>-20min.md` (Tell-Show-Tell).
- `docs/demos/briefs/<scenario-name>-brief.md`.
- A final report: what exists, commands run with output summaries, TESTED vs AUTHORED NOT TESTED list, open items (for example OpAMP key missing, DT token missing).

## Startup
Start only what the demo needs. Check state first with `make status` and `make doctor`. Core: `make up`. Optional profiles: `make up PROFILES="storage"` for S3, `make up PROFILES="splunk"` for Splunk (4 GB, emulated amd64, not together with a fleet of more than 10), `make fleet-apply && make fleet-up N=5` for the fleet. Collectors need `BINDPLANE_OPAMP_ENDPOINT` and `BINDPLANE_SECRET_KEY` in `.env`; if `make doctor` warns they are empty, tell the user how to fill them (Bindplane UI, Collectors, Add collector, copy endpoint and secret key into `.env` themselves) and mark everything that needs a connected collector AUTHORED NOT TESTED. Order: `make scenario-use S=<scenario-name>`, infrastructure (profiles), destinations apply, `make scenario-pipeline-apply`, then `make scenario-up` last so the pipeline is in place before data flows.

## Cleanup
Scoped cleanup only: `make fleet-down`, `make gen-down`, `make rehydrate-down`, `make elastic-down`, `make splunk-down`, `make s3-down`, or `make down` (stops the bdl stack, keeps volumes). Full wipe of the local project is prompt 10 (`make reset`, needs explicit user confirmation). Remove Bindplane resources only by exact `bdl-` name. `make scenario-down` removes only the scenario's own generator containers; `make scenario-clean` also removes generated scenario files and resets SCENARIO to base. The scenario directory stays in the repo.
