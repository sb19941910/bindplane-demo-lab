# 07 Create a rehydration demo

Show archive to S3 and native rehydration of a time window into an analytics destination, and be exact about what the product can and cannot do.

## Input
The incident window the customer cares about (or the instruction to use the last 10 minutes of generated data), the target destination (Splunk, Dynatrace or Elasticsearch).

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
1. Read `docs/demos/rehydration.md` completely. Key facts: the rehydration source has no endpoint parameter; the lab uses `AWS_ENDPOINT_URL_S3` on the `rehydrator` container plus the alias `<S3_BUCKET>.s3` because the receiver forces virtual-host addressing; only OTLP JSON objects can be rehydrated; the time filter is the archive partition time (export time, minute granularity, inclusive end), not the record timestamp; record timestamps are preserved; the checkpoint prevents duplicates; the standalone receiver run is TESTED, the managed Bindplane path is AUTHORED NOT TESTED.
2. Start storage: `make s3-up` (or `make up PROFILES="storage"`), `make archive-apply`, attach `bdl-dest-s3` to the gateway with `make pipeline-apply DESTS=elasticsearch,s3`.
3. Generate data for several minutes (`make gen-up`, optionally `make fault-security-incident`), record `date -u`. `make s3-inspect` must show partition keys growing.
4. Choose START and END in UTC from the partition keys, format `YYYY-MM-DDTHH:MM`. Explain that the window selects objects by when they were written.
5. Run: `make demo-rehydrate START=2026-12-07T13:20 END=2026-12-07T13:40 DEST=bdl-dest-splunk` (use your own window from the partition keys) (managed, needs OpAMP key). Without a key use `make rehydrate-standalone` with the same START and END and say that it only proves the receiver (debug output), not delivery to a destination.
6. Verify at the destination: Splunk `index=bdl_test rehydrated=true | stats count`, Dynatrace `fetch logs | filter rehydrated == true | summarize count()`, or `make elastic-verify`. Timestamps must equal the original event time.
7. Run the same window again to show checkpointing sends nothing. To replay deliberately stop `rehydrator` (`make rehydrate-down`) and remove only volume `bdl_rehydrator-data` after asking the user.

## Deliverables
Rehydration section in the scenario README with the window used, commands, observed counts, tags (standalone TESTED, managed AUTHORED NOT TESTED unless you ran it).

## Startup
Start only what the demo needs. Check state first with `make status` and `make doctor`. Core: `make up`. Optional profiles: `make up PROFILES="storage"` for S3, `make up PROFILES="splunk"` for Splunk (4 GB, emulated amd64, not together with a fleet of more than 10), `make fleet-apply && make fleet-up N=5` for the fleet. Collectors need `BINDPLANE_OPAMP_ENDPOINT` and `BINDPLANE_SECRET_KEY` in `.env`; if `make doctor` warns they are empty, tell the user how to fill them (Bindplane UI, Collectors, Add collector, copy endpoint and secret key into `.env` themselves) and mark everything that needs a connected collector AUTHORED NOT TESTED. Rehydration needs the `storage` profile and, for the managed path, the `rehydrate` profile via `make rehydrate-up`.

## Cleanup
`make rehydrate-down`, `make s3-down` (volumes kept). Deleting archive objects or the rehydrator checkpoint volume needs user confirmation.
