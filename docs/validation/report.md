# Validation report

Independent re-run by the validation-engineer, 2026-12-07, repo commit 4c63ea9 (local, not pushed). Nothing in `docs/demos/*.md` or earlier agent reports was taken as evidence. Rerun everything with `tests/run-all.sh` (areas: `tests/run-all.sh 03 05`). Defect details and proposed fixes: `known-limitations.md`.

Totals from the full run (`tests/run-all.sh`, 159 checks): **PASS 133, FAIL 6, WARN 2, NOT-TESTED 18.**
One further FAIL in that run (`sec.default-pw`) was a bug in my own test (it matched the word in the validation docs); fixed and re-run, now PASS.

Environment facts (length/emptiness checks only, no values read out): `BINDPLANE_OPAMP_ENDPOINT` empty, `BINDPLANE_SECRET_KEY` empty, `DT_ENV_ID` empty, `DT_API_TOKEN` empty; Elastic/Splunk/S3 secrets set; `.env` mode 600. Bindplane CLI works (read-only calls only).

Run state: s3 and splunk were running and left running; Elasticsearch/Kibana were started by me (`make elastic-up`) and stopped again (`make elastic-down`, volumes kept). No `down`/`reset`, no volume deleted, no `bdl_*` volume touched except by single-service restart. Throwaway objects (`_validation/` marker, `spike/year=2026/month=01/`) removed. A stray container `bold_black` pre-existed and was left alone.

## 1 INFRA

| Check | Result | Evidence |
|---|---|---|
| `make doctor` | PASS | exit 0, "all required checks passed"; WARN only for empty OpAMP vars and missing `SAMPLE_DROP_RATIO` |
| Colima profile bdl-lab | PASS | `colima list`: bdl-lab Running 8 cpu 24GiB 150GiB; docker daemon name colima-bdl-lab |
| Container health | PASS | all `bdl-*` containers running, healthchecks healthy (s3, splunk, elasticsearch, kibana) |
| bdl-net | PASS | bridge network exists; every running `bdl-*` container attached |
| Foreign container on bdl-net | FAIL | `bold_black` (bindplane-agent, `/spike/read.yaml`) on bdl-net, unnamed, up 37 min (D3) |
| Ports loopback only | PASS | `docker ps` published ports all `127.0.0.1:`; all compose `ports:` entries start with 127.0.0.1; set within documented list (9200 5601 8333 9333 8000 8088 8089 4317 4318 5514 5515 8081) |
| Persistence, Elasticsearch | PASS | marker doc written, `compose restart elasticsearch` only, marker read back after healthy |
| Persistence, S3 | PASS | marker object written, `compose restart s3` only, same content read back |
| Volume labels vs compose | FAIL | `bdl_elasticsearch-data` label `elasticsearch-data`, compose prompts "Recreate (data will be lost)?" during `make elastic-up` (D5) |
| `make down` covers profiles | FAIL | PROFILES omit fleet/rehydrate/scenario; verified semantics on a throwaway project (D4) |

Persistence proves survival of a process restart on the named volume, not of container re-creation (excluded on purpose).

## 2 PIPELINES

| Check | Result | Evidence |
|---|---|---|
| `make pipeline-check` | PASS | `OK .../bdl-gateway.yaml: 4 sources, destinations ['bdl-dest-elasticsearch']` (code path uses no network; subprocess only in apply/status) |
| `make pipeline-build` (default and all 4 destinations) | PASS | YAML parses, mode 600, 4 sources; local source ids equal the live `bdl-gateway` v3 in Bindplane |
| `make gen-build` | PASS | image `bdl-gen:1` present |
| Generators vs standalone stand-in | PASS | stand-in sink (alias `gateway`, `tests/lib/sink.py`): generated 1835 events in ~28 s, stand-in received 1847 (within 10 percent), `post_errors` 0 |
| Profile switch | PASS | `gen-profile P=high`: security 20 to about 60 eps; `fault-off` writes `{"profile":"normal"}`; `gen-down` removed only generators |
| Managed gateway live ingest/redact/reduce | NOT-TESTED | OpAMP vars empty |
| `pipeline-measure`, `pipeline-apply`, live toggles | NOT-TESTED | need gateway / change SaaS config |

## 3 FLEET

| Check | Result | Evidence |
|---|---|---|
| compose config with fleet profile | PASS | valid; 20 fleet services + loggen; 0 fleet services without the profile; 20 x 256 MB caps |
| YAML parse (fleet.yml, 5 configs, variants) | PASS | `yq` all ok; names start with `bdl-` |
| Refusal with empty vars | PASS | `make fleet-up`: "FAIL: BINDPLANE_OPAMP_ENDPOINT / BINDPLANE_SECRET_KEY empty", no container created; `N=0`, `N=21`, `COLLECTORS=99`, unknown group, `fleet-prune` without CONFIRM all refused |
| Bindplane read-only | PASS | `bindplane get configurations` lists `bdl-gateway` v3 with label `lab=bindplane-demo-lab`; destinations `bdl-dest-elasticsearch`, `bdl-dest-splunk`; rollout `bdl-gateway:3` Stable |
| `bdl-fleet-*` configs in Bindplane | NOT-TESTED | none applied; server validation of the 5 YAMLs untested |
| Registration, rollout, rollback, break/heal, scale, identity | NOT-TESTED | OpAMP vars empty |

## 4 DESTINATIONS

| Check | Result | Evidence |
|---|---|---|
| Elastic up, `make elastic-verify` | PASS | ES+Kibana healthy; "bdl-logs template + ILM present"; strict PASS only on pre-existing docs (3519), provenance unknown (D10) |
| Kibana, data views | PASS | `/api/status` 200; data views `logs-bdl*` and `logs-*` |
| ES auth | PASS | anonymous 401; `elastic:changeme` 401 |
| `make splunk-verify` | PASS | HEC healthy, `index=bdl_test` count 2 after `--send-test` (one test event added to bdl_test) |
| Splunk default password | PASS | `admin:changeme` rejected (401) |
| Destinations in Bindplane | PASS | ES and Splunk exist, secrets not readable; `make dest-render` dry-run ok |
| `bdl-dest-s3`, `bdl-dest-dynatrace` in Bindplane | NOT-TESTED | not applied |
| Dynatrace | NOT-TESTED | DT_* empty |
| Gateway to destinations | NOT-TESTED | OpAMP vars empty |

## 5 S3 / REHYDRATION

| Check | Result | Evidence |
|---|---|---|
| `make s3-up` twice | PASS | both rc 0, "bucket bdl-archive ready", one container; anonymous access 403 |
| `make demo-archive` standalone part | PASS | `archive-apply --dry-run` renders mode-600 file, `otlp_json`; live apply to SaaS not run (NOT-TESTED: gateway to archive/) |
| `make s3-inspect` | PASS | synthetic objects: "Total Objects: 3", "valid OTLP JSON: resourceLogs" |
| Time-range semantics | PASS | window 00:00-00:02 gives 3 objects, 00:00-00:01 gives 2 (end minute inclusive), empty window 0; `start==end` rejected ("ending_time must be at least one minute after starting_time") |
| Original timestamps | PASS | debug output `Timestamp: 2020-01-01 00:00:00 +0000 UTC` for objects in 2026-01-01 partitions |
| Checkpoint via `make rehydrate-standalone` | FAIL | run1 processed 3, run2 processed 3 (D1) |
| Checkpoint via `spike/read-ckpt.yaml` | PASS | run1 3, run2 0 (fresh volume) |
| Prefix coupling | FAIL | make target reads `spike`, archive writes `archive` (D2) |
| Managed rehydrator | NOT-TESTED | OpAMP vars empty |

## 6 SCENARIOS

| Check | Result | Evidence |
|---|---|---|
| `make scenario-check S=all` | PASS | 6 scenarios PASS (compose config, overlay pipeline build, README sections) |
| Bad inputs | PASS | unknown scenario and missing `S` refused |
| `scenario-use` round trip | PASS | manufacturing, retail, financial-services: SCENARIO line written, hash of all other `.env` lines unchanged; restored to base: whole `.env` hash identical (5792cfb2a9436137) and mode 600 |
| Isolation | PASS | rendered config of s3/splunk/elasticsearch/kibana identical with each scenario active; no scenario containers created |
| `scenario-up` | NOT-TESTED | needs gateway |

## 7 REUSABILITY

| Check | Result | Evidence |
|---|---|---|
| Fresh clone, `claude/ci/run-all.sh` | PASS | "ALL CHECKS PASSED" (compose-config 12 combos, shellcheck, python compile, secret scan, docs, prompts) |
| Doctor, no `.env` / placeholder `.env` | PASS | fails as expected; WARN on message: only says "compose config invalid" (D7) |
| `make env` then doctor in clone | PASS | `.env` mode 600, doctor passes, OpAMP hint shown; pipeline-check and scenario-check S=all work in clone |
| README targets | PASS | every `make <target>` in README, CLAUDE, docs, prompts, scenarios exists; all quick-start targets exist |
| Quick-start accuracy | WARN | `make up` already starts gateway and generators; `make gen-up` redundant (D8) |
| Prompts 01-10 | PASS | all present, 545 to 1040 words, six required sections, no placeholders; slash commands bdl-01..10 exist |
| CI workflow lint | PASS | parses, 7 jobs, scripts exist, `contents: read`; yamllint (scratch venv) clean. actionlint NOT-TESTED (not installed) |

## 8 SECURITY

| Check | Result | Evidence |
|---|---|---|
| Secret scan, worktree and full history | PASS | `tests/lib/secret_scan.py`: 6 exact `.env` secret values plus AKIA, gh*_, dt0c01, bearer, private key, long hex; worktree 0, history 1 commit 6683 lines 0, `.env` never committed. Positive control on a scratch repo detected both a leaked value and an AKIA key, printing only paths |
| `.env` mode and ignore | PASS | 600; ignored, untracked; `.build/` ignored, mode 700, rendered files 600 |
| Compose credentials | PASS | no literals; secrets via `${VAR:?}`; no Bindplane API key in containers |
| Default passwords | PASS | none in repo; ES/Splunk reject `changeme` |
| Destination secret refs | PASS | `${VAR}` placeholders plus `sensitive: true`; Bindplane returns no secret on read |
| TLS skip verify | PASS | `insecure_skip_verify` on Splunk HEC documented as lab only; also listed in known-limitations |
| CI secret scan scope | FAIL | files only, not history (D6) |

## Ranked defects

1. D1 `make rehydrate-standalone` has no checkpoint; docs claim it does.
2. D2 standalone reads prefix `spike`, archive writes `archive`; demo-archive output is not replayable.
3. D4 `make down`/`ps`/`logs` ignore fleet, rehydrate, scenario profiles.
4. D5 `bdl_elasticsearch-data` label mismatch triggers a data-loss prompt.
5. D3 standalone rehydrate never exits; stray `bold_black` on bdl-net.
6. D6 CI secret scan skips history; D7 to D10 minor (doctor message, README order, `.env` key, verify window).

## Re-validation after fixes (2026-12-07, same day)

Full re-run: `tests/run-all.sh` **PASS 139, FAIL 1, WARN 2, NOT-TESTED 19** (before: PASS 133, FAIL 6, WARN 2, NOT-TESTED 18; the added checks are new tests for FORCE replay and no-linger). `claude/ci/run-all.sh`: ALL CHECKS PASSED (shellcheck and yamllint SKIP if not installed). The one remaining FAIL is `infra.network-foreign`: container `bold_black` (not created by this work, deliberately left alone).

| Defect | Status | Evidence |
|---|---|---|
| D1 checkpoint | FIXED | `make rehydrate-standalone` now runs `spike/read-ckpt.yaml` with volume `bdl-rehydrate-ckpt`, `--user 0`. Objects in 3 distinct minutes: run1 processed 3, run2 0, run3 0; `FORCE=1` (or `RESET_CHECKPOINT=1`) then replays: 3. Docs/README updated. Caveat found: objects in the SAME minute partition converge one per run (3,2,1,0), a vendor behaviour, documented in `docs/demos/rehydration.md` |
| D2 prefix | FIXED | One variable `S3_ARCHIVE_PREFIX` (default `archive`, `s3-lib.sh`) is rendered into `bdl-dest-s3`, `bdl-rehydrate` and is the default `RH_PREFIX` of the standalone reader. Round trip (standalone writer `make archive-standalone`, same exporter settings as `bdl-dest-s3`): 3 objects under `archive/year=.../minute=13/`, `s3-inspect` valid OTLP JSON, `rehydrate-standalone` read them and emitted the records. Managed path (gateway to bdl-dest-s3, rehydrator) still NOT-TESTED (no OpAMP key). Test objects removed afterwards |
| D3 lingering | FIXED | Script runs detached, stops and removes the container after "Finished rehydrating objects" (or crash, or `RH_TIMEOUT`, trap on INT/TERM). `docker ps -a` shows no `bdl-rehydrate-standalone` after runs; invalid window returns non-zero with the receiver's message |
| D4 down/ps/logs | FIXED | `ALL_PROFILES := splunk storage fleet rehydrate scenario` used by down, ps, logs, reset; `down` has no `--remove-orphans`, no `-v`. `compose config` with all profiles lists 34 services. Throwaway project `bdlthrowaway`: plain `down` left f/r/s containers, down with the profile set removed all (then deleted) |
| D5 volume label | FIXED (no data touched) | Root cause: compose key `bdl_elasticsearch-data` plus `lab` label differed from the existing volume (`com.docker.compose.volume=elasticsearch-data`, no `lab`). Compose key is now `elasticsearch-data` (name unchanged, no labels) in core.yml and elastic.yml; `ensure-core.sh` labels by key. `compose --dry-run up --no-recreate` and `run kibana-setup` show no "Recreate" prompt; `elastic-up` uses `--no-recreate`; volume untouched. Test infra.volume-labels now checks the real prompt |
| D6 history scan | FIXED | `claude/ci/secret-scan.sh` scans all revs with `git grep` (prints short commit, path, line number only); exclusions narrowed (placeholder words only for the two generic rules). Positive control in a scratch repo: key committed then deleted is flagged. Workflow already has `fetch-depth: 0` |
| D7 doctor | FIXED | placeholder `.env` now prints "required variable ELASTIC_PASSWORD is missing a value ... run: make env" |
| D8 README | FIXED | `make gen-up` removed from quick start; note that `make up` starts the generators |
| D9 `.env` | FIXED | `scripts/gen-env.sh` appended `SAMPLE_DROP_RATIO`, mode 600, doctor no longer warns |
| D10 verify window | NOT-FIXED | not in scope of this round |
| GitLab wording | FIXED | docs/architecture/*.md, gap-analysis.md, enablement-engineer.md now say GitHub / `.github/workflows/ci.yml` |

## Pass 2 (live): real Bindplane SaaS, managed collectors

Run 2026-12-08 against the shared Bindplane project (only `bdl-*` resources touched), collector image 1.113.1 (`observiq/bindplane-agent:1.114.1` also publishes an arm64 manifest, checked with `docker manifest inspect`; not adopted). OpAMP key and Dynatrace values were present (presence only checked, never printed). Dynatrace verified by DQL through the Dynatrace MCP tool (token lacks `logs.read`). Foreign collectors in the project are not listed. New test area: `tests/09-live.sh` (read-only, skips without key/gateway).

Before pass 2: 18 NOT-TESTED. After: 15 retired to PASS, 2 stay NOT-TESTED (progressive rollout, Dynatrace live check not automated in `tests/`), 1 PARTIAL (managed rehydration, duplicates on restart).

| Item | Result | Evidence |
|---|---|---|
| `make doctor` with real OpAMP vars | PASS | "all required checks passed" |
| Apply destinations elasticsearch/splunk/dynatrace/s3 | PASS | `bdl-dest-dynatrace:1 created`, `bdl-dest-s3:1 created`, others unchanged; no server-side validation errors |
| `pipeline-apply`, `fleet-apply` (5 configs + `bdl-dest-fleet-otlp`), `rehydrate-apply` | PASS | all "created/configured", rollouts Stable |
| Gateway registers, config via label, rollout | PASS | `bindplane get agents`: bdl-gateway Connected, config `bdl-gateway:N`, labels `configuration=bdl-gateway,lab=bindplane-demo-lab,...`; rollout Stable |
| Data in Elasticsearch via managed gateway | PASS | `make elastic-verify` PASS (5106 then 68652 docs/h); attributes `bdl.pipeline=bdl-gateway`, `demo.mock=true` |
| Data in Splunk via managed gateway | PASS | `make splunk-verify` count 2892 to 64890 (security/network sources only, by design) |
| Dynatrace logs / metrics / spans | PASS | DQL: logs `bdl.pipeline=="bdl-gateway"` 1732 in 15 min; timeseries `http.server.request.count` by service.name; spans `GET /` frontend 308 in 2 min only after fix D12 |
| S3 archive via gateway to bdl-dest-s3 | PASS | `make s3-inspect`: ~27k objects on 08.12., valid OTLP JSON (logs, metrics, traces) |
| Real `pipeline-measure` on managed gateway | PASS | defaults (noise filter + 50% sampling): in 3268 logs, out 1040 docs, 68.2% reduction; reduce-off: 3276 in, 3273 out, 0.1%; drop DEBUG only: 3261 in, 2834 out, 13.1%. Bytes figure is an estimate (docs x avg size); store delta is compressed |
| Destination failure: stop Splunk | PASS | gateway logged "Exporting failed. Will retry" for splunk_hec; Elasticsearch kept ingesting; after start, Splunk count rose 24102 to 30016, retries stopped |
| `fleet-up N=5`, status, labels | PASS | 5 collectors Connected with `configuration=bdl-fleet-<group>` labels, ~58 MiB each |
| `fleet-rollout` production v2 | PASS | `bdl-fleet-production:2` Stable, collector on :2 |
| `fleet-scale COLLECTORS=10` | PASS | 10 connected, 54-61 MiB each of 256 MiB |
| `fleet-failure` / `fleet-recover` | PASS | stopped collector shown Disconnected (heartbeat lag ~45 s to 2 min), after recover 0 disconnected, same identity |
| `fleet-break` / `fleet-heal` | PASS | rollout `bdl-fleet-development:2` Error (1 error, 1 waiting), failing collector reports "invalid configuration" and keeps old config; heal -> `:3` Stable 2/2 |
| `fleet-rollback` | PASS | production v3 created from base YAML, Stable (CLI re-apply, not the UI action) |
| `fleet-down` + `fleet-prune CONFIRM=yes` | PASS | 0 `bdl-fleet` collectors left in Bindplane afterwards |
| Managed rehydration `bdl-rehydrate` to Splunk | PASS with caveat | needed fix D13; window 08:16-08:18 UTC: 9831 events with `rehydrated=true`, original `_time` kept (08:16 to 08:18), `ending_time` includes the end minute |
| Rehydration checkpoint | PARTIAL | after container re-create only the last partition (08:18 minute, about 3270 events) was replayed again: 13105 total. Earlier minutes not replayed. At-least-once, duplicates at the boundary |
| Duplicates vs live delivery | PASS (expected) | replay into the same Splunk index doubles events already delivered live (distinct `_raw` 4439 of 10352 in window): use a separate index for demos |
| Scenario `financial-services` live | PASS | `scenario-pipeline-apply` (`bdl-gateway:12`), `scenario-up`; scenario-tagged docs: Elasticsearch 4172, Dynatrace 1174, Splunk 2321 in 5 min; restored `SCENARIO=base` |
| Progressive rollout | NOT-TESTED | UI only |
| Dynatrace check in `tests/` | NOT-TESTED | DQL via MCP, not scriptable with this token |

Defects found and fixed in pass 2:
- D10 `bdl-dest-dynatrace` only sent Logs, Metrics; added Traces (destination + `bdlpipe/core.py` routes). Spans reached Dynatrace only after this.
- D11 `make pipeline-live-*` read `BDL_DESTINATIONS` from the process environment only (make does not load `.env`), so every live toggle silently rebuilt `bdl-gateway` with Elasticsearch only and dropped Splunk/Dynatrace/S3 (archive gap 08:0x to 08:11). `pipeline.py` now falls back to `.env`; `.env` has `BDL_DESTINATIONS=elasticsearch,splunk,dynatrace,s3` (non-secret).
- D12 `bdl-rehydrate` source `storage_directory: /storage/rehydrate` does not exist in the container; collector rejected config. Now `/storage` (the mounted volume).
- D13 `make rehydrate-apply` does not start a rollout; run `bindplane rollout start bdl-rehydrate` (or `demo-rehydrate` after a first rollout).
- Observed: another process (probably a parallel test/README run) switched SCENARIO to enterprise-it and started fleet containers while I measured; counters reset once (invalid measurement discarded and repeated). Parallel sessions on the same `.env` are not safe.
