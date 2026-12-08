# Archive and native rehydration (S3)

Owner: storage-rehydration-engineer. Status legend: TESTED (evidence below) / NOT-TESTED / UNSUPPORTED.

## Verdict (contract section 5)
**NATIVE-OK against local S3 (SeaweedFS), with one required trick.** The Bindplane rehydration receiver has no endpoint
parameter, but it honours the AWS SDK environment variable `AWS_ENDPOINT_URL_S3` (TESTED, standalone collector, bindplane-agent 1.113.1,
receiver `awss3rehydrationreceiver v1.4.0`). It uses virtual-host addressing (`<bucket>.<endpoint-host>`), which cannot be
switched off by an environment variable. The lab therefore gives the `s3` service a network alias `<S3_BUCKET>.s3` and starts SeaweedFS with
`-s3.domainName=s3`, so `http://bdl-archive.s3:8333` works. No replay script is involved: the replay is done by the vendor receiver.
Fallback if this ever breaks: a real AWS S3 bucket (request variables via `docs/architecture/env-requests.md`).

## Components
| Piece | Path | Status |
|---|---|---|
| SeaweedFS `s3` + bucket job | `infrastructure/compose/storage.yml` (profile `storage`) | TESTED |
| Archive destination `bdl-dest-s3` (type `aws_s3`) | `configurations/archiving/bdl-dest-s3.yaml` | TESTED live (gateway wrote valid OTLP JSON via it) |
| Config `bdl-rehydrate` (`aws_s3_rehydration_v2`) | `configurations/rehydration/bdl-rehydrate.yaml` | TESTED live after fix (storage_directory `/storage`); run `bindplane rollout start bdl-rehydrate` after `rehydrate-apply` |
| `rehydrator` collector (profile `rehydrate`) | `storage.yml` | TESTED live (Connected, config bdl-rehydrate attached) |
| Standalone native receiver run (checkpointed, self-terminating) | `make rehydrate-standalone` (`infrastructure/storage/rehydrate-standalone.sh`, config `spike/read-ckpt.yaml`) | TESTED |
| Standalone archive writer (same prefix/layout as `bdl-dest-s3`, no OpAMP) | `make archive-standalone` | TESTED |
| Spike configs | `infrastructure/storage/spike/` | TESTED |

## Make targets (`make/storage.mk`)
`s3-up`, `s3-down`, `s3-inspect [PREFIX=]`, `archive-apply [ARGS=--dry-run]`, `archive-status`, `demo-archive`,
`rehydrate-apply START= END= [DEST=bdl-dest-elasticsearch|splunk|dynatrace]`, `rehydrate-up`, `rehydrate-down`,
`archive-standalone [N=]`, `rehydrate-standalone START= END= [RH_PREFIX=] [FORCE=1]`, `demo-rehydrate START= END= [DEST=]`. Times are UTC, `YYYY-MM-DDTHH:MM`.
Only bdl- resources are applied.

**One prefix variable.** `S3_ARCHIVE_PREFIX` (default `archive`, set in `infrastructure/storage/s3-lib.sh`) is rendered into `bdl-dest-s3` (write), `bdl-rehydrate` (managed read) and is the default `RH_PREFIX` of `make rehydrate-standalone`. Override `RH_PREFIX=spike` to read the old spike objects.

**Standalone vs managed.** Standalone (`archive-standalone`, `rehydrate-standalone`): plain collectors started by script, no Bindplane or OpAMP key, TESTED round trip below. Managed (`demo-archive` through the gateway, `rehydrate-apply`/`rehydrate-up`): NOT-TESTED, needs `BINDPLANE_OPAMP_ENDPOINT`/`BINDPLANE_SECRET_KEY`. Both use the same exporter/receiver settings and object layout.

## Evidence (all run on colima-bdl-lab)
1. Auth: `curl http://127.0.0.1:8333/bdl-archive` -> `403` without credentials. Bucket created by `s3-setup` (`bucket bdl-archive ready`).
2. Write path (TESTED): upstream `awss3` exporter in bindplane-agent 1.113.1, `endpoint: http://s3:8333`, `s3_force_path_style: true`,
   `otlp_json`, `compression: gzip`, partition `year=%Y/month=%m/day=%d/hour=%H/minute=%M` (`infrastructure/storage/spike/write.yaml`).
   Result: `spike/year=2026/month=12/day=07/hour=13/minute=27/logs_346039103.json.gz` etc. (3 objects). `make s3-inspect` decodes the newest:
   `valid OTLP JSON: resourceLogs records/points/spans: 1`.
3. Read path, endpoint only (TESTED, negative): `AWS_ENDPOINT_URL_S3=http://s3:8333` is honoured but yields
   `dial tcp: lookup bdl-archive.s3 ... no such host` (virtual-host style). With the alias + `-s3.domainName=s3`:
   `Rehydrating new batch of objects ... number of objects: 3`, records emitted with body and **original timestamps**
   (a record stamped now-2h rehydrated as `11:27:32`, not as replay time).
4. Time filter (TESTED): window `13:27`-`13:28` -> 2 of 3 objects processed; window `13:28`-`13:29` -> minute 28 and 29 objects.
   Filtering is on the **object key partition (write time of the archive batch)**, inclusive of the end minute, not on the record timestamp.
5. Checkpoint (TESTED, `file_storage` extension, named volume `bdl-rehydrate-ckpt`, container runs as root so the volume is writable): `make rehydrate-standalone` uses it. Objects in 3 different minutes: run 1 `objects processed: 3`, run 2 over the same window `0`, run 3 `0`; `FORCE=1` (or `RESET_CHECKPOINT=1`) deletes the volume first and replays (`3`). The collector is stopped and removed by the script after `Finished rehydrating objects` (no lingering container; `RH_TIMEOUT`, default 120 s).
   Vendor caveat (measured): several objects in the SAME minute partition are not all marked on run 1; consecutive runs re-emitted them one by one (3, 2, 1, 0). Checkpointing is exact for objects in distinct minutes and converges for same-minute objects; do not rely on 'exactly once' inside one minute. The spike config without storage (`spike/read.yaml`) replays the whole window every run. The Bindplane source has `storage_enable` default true.
5b. Round trip (TESTED, standalone writer + standalone reader, same prefix): `make archive-standalone N=3` wrote `archive/year=2026/month=12/day=07/hour=14/minute=13/logs_*.json.gz` (3 objects); `make s3-inspect PREFIX=archive/` decoded valid OTLP JSON; `make rehydrate-standalone START=2026-12-07T14:12 END=2026-12-07T14:14` read `s3://bdl-archive/archive` and emitted the records (`standalone archive record N`).
6. Not covered: `delete_on_read` (not exercised), metrics/traces rehydration (only logs tested), objects not written by the Bindplane/awss3 exporter.

## Scenario: security investigation (reprocess historical telemetry)
Story: a SOC analyst learns of a suspicious login pattern from last night. Raw security logs were not kept in the SIEM (filtered at the edge to save licence cost) but were archived cheaply in S3.
1. Start the stack with `make s3-up` and (when the OpAMP key exists) `make colima-up up PROFILES="storage splunk"` through infra targets; attach `bdl-dest-s3` (after `make archive-apply`) to `bdl-gateway` next to the SIEM destination. NOT-TESTED in Bindplane.
2. Generate security telemetry (pipeline-engineer generators, e.g. syslog/auth-style source `gen-security`). Record the time (`date -u`).
3. `make s3-inspect` shows `archive/year=.../minute=...` objects growing. Stop generation (`make gen-down` from pipeline owner, or stop the generator container).
4. Choose the incident window from the partition keys (UTC minute). Example: `START=2026-12-07T13:20 END=2026-12-07T13:40`.
5. Rehydrate natively: `make demo-rehydrate START=... END=... DEST=bdl-dest-splunk` (managed; needs OpAMP) or, without Bindplane, `make rehydrate-standalone START=... END=...` (TESTED; logs to the collector's debug exporter).
6. Reprocess: the `mark-rehydrated` processor adds `rehydrated=true` and `rehydrate.window`; add masking/enrichment/parsing processors to `bdl-rehydrate` as needed (e.g. the Dynatrace enrichment type).
7. Route to Splunk (`index=bdl_test`) or Dynatrace (logs). Verify: Splunk `index=bdl_test rehydrated=true | stats count`, Dynatrace `fetch logs | filter rehydrated == true | summarize count()`, or Elastic via `make elastic-verify`. Timestamps must equal the original event time.
8. Re-run step 5 with the same window: with checkpointing nothing is re-sent (standalone: `FORCE=1` replays on purpose). For the managed path, to replay again stop `rehydrator`, remove volume `bdl_rehydrator-data` (or change `storage_directory`).
Steps 1, 5 (managed), 6-7 TESTED live 2026-12-08 (window 08:16-08:18 UTC to Splunk: 9831 events, original timestamps kept). Caveat: after re-creating the rehydrator the last partition (08:18) replayed (13105 total), earlier minutes did not; end minute is inclusive; replay into the live index duplicates events.

## Compatibility and limitations
- Only OTLP JSON (plain or gzip) objects can be rehydrated: keep the destination marshaler `otlp_json`; `otlp_proto`, `body`, `sumo_ic` are not rehydratable (docs, NOT-TESTED).
- The source has no endpoint/credential parameters. The collector needs `AWS_ENDPOINT_URL_S3`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_REGION` as container environment. Any collector that should rehydrate must get these (the `rehydrator` service does; the gateway/fleet do not).
- Virtual-host addressing is mandatory for the source; local alias `<bucket>.s3` solves this only on `bdl-net`. A different bucket name needs the alias recreated (`make s3-up` recreates it from `S3_BUCKET`).
- Destination `bdl-dest-s3` `endpoint`: whether Bindplane's wrapper enables path-style when `endpoint` is set is NOT-TESTED; the alias makes both styles work.
- Time filter is by archive partition (export time), minute granularity, inclusive end. Late/backfilled records with old timestamps land in the partition of their export time.
- The checkpoint directory must be writable by the collector user; the standalone script runs with `--user 0` for the fresh volume (rehydrator runs as root for that reason).
- `aws_s3_event_v2` needs SQS and is not usable with SeaweedFS. Real AWS S3 is the documented fallback and the only option for SQS-based flows.
- SeaweedFS healthcheck uses master (9333) and S3 (8333) ports; first object write after start can take a few seconds.
- ObservedTimestamp of rehydrated records is unset (0); only `Timestamp` is preserved.
