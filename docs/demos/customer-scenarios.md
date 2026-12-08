# Customer scenarios (overlays on the shared lab)

Status tags: TESTED = verified offline (`make scenario-check S=all`), NOT-TESTED = needs live Bindplane/containers, UNSUPPORTED = not available.

## Mechanism (contract 2.7)
`scenarios/<name>/` holds `scenario.env` (EPS, SEED, `CUSTOMER`, `BDL_DESTINATIONS`, fleet size; no secrets), `generators.yml` (compose override: scenario EPS/SEED on the base `gen-*` plus extra `gen-<abbr>-*` services, profile `scenario`, label `scenario=<name>`), optional `fleet.overlay.yml` (site/region/env labels and agent names for `fleet-1..20`), `pipeline.overlay.py` (bdlpipe insert points `post-parse`, `pre-route`, `dest:<type>`, `route:<source-id>`) and `README.md` (12 required sections, mermaid diagram).
`make scenario-use S=<name>` writes `SCENARIO=` into `.env` (only that line, value never printed) and generates `.build/scenario.env`, `.build/compose.scenario.yml` (picked up by `scripts/compose.sh`) and `.build/scenario.overlay.py`. The base never contains customer names; the `customer` attribute comes from `${CUSTOMER}`.

| Scenario | Story | Destinations | Extra generators |
|---|---|---|---|
| `base` | neutral reference, no overlay | elasticsearch | none |
| `manufacturing` | 3 plants, OT network telemetry, plant/line/zone context | dynatrace, elasticsearch | line-a, line-b, edge |
| `retail` | stores/regions, fleet expansion 5-10-20, loyalty-id masking | elasticsearch, dynatrace | pos-emea, pos-amer |
| `financial-services` | SIEM optimisation (Splunk relevant only), S3 archive, rehydration, IBAN masking | elasticsearch, splunk, dynatrace, s3 | fw, auth |
| `enterprise-it` | dev/test/prod, governance attributes, per-destination rules | all four | dev, prod |
| `admiral-siem` | reference port of `~/admiral-demo` SIEM reduction (concepts only) | elasticsearch (SIEM), dynatrace | siem-fw |

## Commands
| Target | Effect |
|---|---|
| `make scenario-list` | scenarios, active one marked `*` |
| `make scenario-use S=<name>` | activate (see above) |
| `make scenario-check S=<name\|all>` | offline: files, env keys, `docker compose config -q` (core + all modules + scenario), `pipeline.py check --overlay`, routes subset of destinations, customer from `CUSTOMER`, OTTL bracket balance, README sections |
| `make scenario-pipeline-check` / `scenario-pipeline-apply` | build / apply+rollout `bdl-gateway` with the active overlay and destinations |
| `make scenario-up` / `scenario-down` | start generators / remove only the scenario's own `gen-<abbr>-*` containers |
| `make scenario-status` | active scenario and its containers |
| `make scenario-clean` | scenario containers, generated files, `SCENARIO=base` |

## Isolation
- Switching changes only `.env` `SCENARIO`, `.build/scenario.*`, `.build/compose.scenario.yml`. No shared container is stopped or deleted; no global `down`/`reset`.
- Scenario services have no ports, volumes, `container_name` or networks beyond `bdl-net`, are named `gen-*`, and are labelled `scenario=<name>` (enforced by `scenario-check`).
- Base `gen-*` and `fleet-*` services keep running with old settings until recreated (`make gen-up`, `make fleet-up`); that is how the overlay takes effect, and `scenario-clean` + recreate reverts it.
- Only one `bdl-gateway` Configuration exists in Bindplane: `scenario-pipeline-apply` replaces its content (new version, rollback via Bindplane). Per-scenario build artifacts live in `.build/scenarios/<name>/`.

## Evidence
`make scenario-check S=all` result: PASS for all six scenarios (compose config valid, pipeline builds with overlay, README sections present). Live behaviour (collectors, destinations, rollouts) is NOT-TESTED; generator sources are limited to app, infra, security, network (no OPC UA/Modbus, Windows, Entra, EDR: UNSUPPORTED).

## Pass 2 (live)
`financial-services` TESTED live 2026-12-08: `scenario-pipeline-apply`, `scenario-up`, data in Elasticsearch, Splunk and Dynatrace tagged `bdl.scenario=financial-services`. The other scenarios remain tested offline only.
