# Troubleshooting (issues seen while building the lab)

Always start with `make doctor` and `make status`. Logs: `make logs S=<service>`. Never paste `.env` contents into issues or chats.

## Network bdl-net missing or "network declared as external, but could not be found"
Cause: all compose modules declare `bdl-net` as external. Two modules started in parallel, or a reset removed it, and Compose failed on the missing network.
Fix: `make ensure-network` (idempotent) or `make up-core`. `scripts/compose.sh` also creates it before up, run, create, start and restart. Use make targets, not raw `docker compose`.

## Another session or terminal changed the lab under me (shared state)
Symptom: `SCENARIO` in `.env` is not what you set, fleet or scenario containers you did not start are running, a measurement suddenly looks wrong (for example an invalid reduction number), or a scenario you started is gone.
Cause: two sessions (for example two Claude Code runs, or a test run and a README or demo rehearsal) share one `.env`, one Colima profile, one compose project `bdl` and one Bindplane config `bdl-gateway`. The compose lock only serializes single compose commands. It does not stop one session from switching the scenario or tearing down another session's containers. This happened during live validation: a scenario switch and a `scenario-down` from a parallel session invalidated one run.
Fix: work with one session at a time. Before you start: `make scenario-status` and `make ps`. If something is running that you did not start, stop and find out who owns it. Repeat any measurement that overlapped with another session. A second clone does not isolate the lab, because it uses the same VM, project and Bindplane resources.

## Concurrent compose runs fail or race (concurrent compose)
Symptom: duplicate network create errors, two builds of the generator image, orphan removal warnings when two agents or terminals start things at once.
Cause: parallel `docker compose up` in one project.
Fix: mutating compose calls are serialized by `scripts/lock.sh` (lock directory `.build/lock`, stale pid takeover). Use `make` only. If a run was killed and the lock remains, wait for the stale-pid takeover or check `.build/lock/pid` belongs to no running process before removing the directory. The generator image is built once (`make gen-build`, compose uses `pull_policy: never`).

## Splunk: container restarts after about 7 minutes, ansible chown errors
Symptom: Splunk start loops, ansible `chown -R` fails after 60 retries.
Cause: any bind mount (even `:ro`) under `/opt/splunk` breaks the image's ownership step.
Fix: do not mount into `/opt/splunk`. The index `bdl_test` is created through the REST API by `infrastructure/destinations/scripts/splunk-setup.sh` (run by `make splunk-up`). Also: `SPLUNK_PLATFORM=linux/amd64` must be set (emulated, vendor-unsupported), and the Splunk General Terms must be accepted by the env in `splunk.yml`. First start takes minutes, later about 90 seconds.

## Collectors do not connect, or start with empty OpAMP variables
Symptom: collectors restart, never appear in Bindplane Collectors, or the container starts with an empty endpoint.
Cause: `BINDPLANE_OPAMP_ENDPOINT` or `BINDPLANE_SECRET_KEY` empty in `.env` (compose passes empty strings). `make doctor` warns about it and `make fleet-up` refuses.
Fix: Bindplane UI, Collectors, Add collector, copy `--endpoint` and `--secret-key` into `.env` yourself, then restart the collectors (`make fleet-down && make fleet-up N=5`, or recreate the gateway). Without the key only the standalone tests (`make rehydrate-standalone`, the stand-in measurement) work. Also run `make env` to add any variables that are missing from an older `.env`.

## Colima memory pressure when the dynatrace-lab VM runs too
Symptom: slow docker, OOM kills, Elasticsearch restarts, swap on the host.
Cause: profiles `bdl-lab` (24 GiB) and `dynatrace-lab` (k3d) both reserve RAM on the same Mac.
Fix: check `make status` and `make doctor` (host reclaimable memory). Stop optional profiles first (`make splunk-down`, `make fleet-down`), lower `FLEET_SIZE`, keep Splunk away from a large fleet. Stop `dynatrace-lab` only if you own it and agree; this repo never stops it automatically. `make colima-down` stops only `bdl-lab`.

## S3 rehydration fails with "no such host bdl-archive.s3" (virtual-host addressing)
Symptom: rehydrator logs `dial tcp: lookup bdl-archive.s3 ... no such host`.
Cause: the Bindplane rehydration receiver has no endpoint parameter and forces virtual-host addressing (`<bucket>.<host>`). `AWS_ENDPOINT_URL_S3` redirects the SDK, but the bucket-prefixed hostname must also resolve.
Fix: run `make s3-up`. It gives the `s3` service the network alias `<S3_BUCKET>.s3` and starts SeaweedFS with `-s3.domainName=s3`. If you changed `S3_BUCKET` in `.env`, rerun `make s3-up` to recreate the alias. The alias only exists on `bdl-net`. A different network needs real AWS S3.

## Rehydration returns nothing or only part of the data
The time filter is the archive partition time (when the batch was written, UTC, minute granularity, inclusive end), not the record timestamp. Use `make s3-inspect` to read the partition keys and choose START and END from them (`YYYY-MM-DDTHH:MM`). A second run over the same window returns nothing because the checkpoint volume remembers processed objects. To replay, stop `rehydrator` and remove only `bdl_rehydrator-data`. Only OTLP JSON objects are readable.

## Elasticsearch shows no metrics
Expected. The legacy `elasticsearch` destination carries logs and traces. Metrics go to S3 and Dynatrace.

## Rollback in the Bindplane UI, progressive rollout missing
Rollback is a UI action (configuration, History, Roll forward to this version). Progressive rollout stages are Enterprise and UI only. `make fleet-rollback` re-applies the known-good YAML as a new version (not tested yet).

## Bindplane apply rejected or touches the wrong resource
Names must start with `bdl-`. Never run an unscoped `bindplane delete`. Generated files live in `.build/` (mode 600) and are rewritten by the apply targets.

## Image pulls are slow or fail
Splunk is 7.8 GB, Elastic about 1.5 GB per image, collector 816 MB. Pre-pull on a good network before a session. Docker CLI and Compose live in `~/.local/bin`; make adds that to PATH, but a bare terminal may not.
