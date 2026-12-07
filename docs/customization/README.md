# Customization and onboarding

## Customize with Claude

The lab is designed so Claude Code adapts it per customer without touching shared infrastructure. Everything customer-specific lands in `scenarios/<name>/`.

Workflow (slash commands wrap the prompts in `claude/prompts/`):

| Step | Slash command | Prompt | Result |
|---|---|---|---|
| 1 | `/bdl-01-analyze-customer` paste the customer notes | 01 | brief in `docs/demos/briefs/` with gaps and honest status |
| 2 | `/bdl-02-create-customer-demo` paste the request | 02 | scenario overlay, validation, docs |
| 3 | `/bdl-03-add-data-source`, `/bdl-04-add-destination`, `/bdl-05-customize-fleet` | 03 to 05 | only if the base lacks something |
| 4 | `/bdl-06-create-security-demo`, `/bdl-07-create-rehydration-demo` | 06, 07 | SIEM optimization and rehydration stories |
| 5 | `/bdl-08-create-demo-script` | 08 | Tell-Show-Tell scripts for 10, 15, 20 and 30 minutes |
| 6 | `/bdl-09-validate-demo` | 09 | evidence per step, go or no-go |
| 7 | `/bdl-10-reset-environment` | 10 | scoped reset |

Example input for step 2: "Manufacturing customer, 15 factories, wants Dynatrace, Splunk and S3, central management of all collectors, filtering of noisy logs, SIEM optimization, rehydration, 20 minute demo." The prompt maps it to fleet groups and sites, the three destinations, per-destination processors and a rehydration window, and states what is only AUTHORED NOT TESTED (no OpAMP key, no Dynatrace token) or UNSUPPORTED.

Rules Claude follows (also in `CLAUDE.md`): reuse base components, overlays only for customer content, only `bdl-*` Bindplane resources, no secrets, make targets only, evidence for every claim.

### Where to change what
| Goal | Change |
|---|---|
| Volume, event rates, customer name | `scenarios/<name>/scenario.env` (only allow-listed non-secret keys) |
| Extra data sources | `scenarios/<name>/generators.yml` and prompt 03 |
| Processing (filter, sample, mask, route) | `scenarios/<name>/pipeline.overlay.py` |
| Site names and labels of fleet collectors | `scenarios/<name>/fleet.overlay.yml` |
| Fleet groups and sizes | prompt 05, `configurations/fleet/`, `make fleet-scale` |
| New destination | prompt 04 |
| Story and demo script | scenario README, `docs/demos/scripts/` |

Existing scenarios to copy from: base, admiral-siem, manufacturing, retail, financial-services, enterprise-it (`make scenario-list`). Validate with `make scenario-check S=<name>`. Templates: `claude/templates/scenario/` and `claude/templates/demo-script.md`.

## Colleague onboarding

Goal: a colleague runs a demo from a clean Mac in under an hour (plus image pulls).

1. Get repo access (private GitHub repository `sb19941910/bindplane-demo-lab`) and clone it.
2. Install Colima, Docker CLI, Docker Compose, `make`, `jq`, `yq` and the Bindplane CLI. Create a Bindplane CLI profile for your own Bindplane project and test `bindplane get configurations`.
3. Read `CLAUDE.md` and the `bdl-` rule in `README.md`. If your project is shared with other people, you only ever touch `bdl-*` resources.
4. `make setup`. This writes `.env` with random local passwords. Then edit `.env` yourself: OpAMP endpoint and secret key (Bindplane UI, Collectors, Add collector, copy from the install command), optionally Dynatrace ID and token. Never commit or paste `.env`.
5. `make doctor` until no FAIL line remains. Read the WARN lines.
6. `make gen-build`, `make up`, `make elastic-apply`, `make pipeline-apply`, `make gen-up`, `make pipeline-measure SECS=60`. Open Kibana and the Bindplane Collectors page.
7. Try the fleet (`make fleet-apply`, `make fleet-up N=5`) and read `docs/demos/fleet-management.md`.
8. Create your first scenario with `/bdl-02-create-customer-demo`, then a script with `/bdl-08-create-demo-script`, then validate with `/bdl-09-validate-demo`.
9. If something breaks, `docs/troubleshooting/README.md`.

Before a customer session: pre-pull images, run prompt 09, start 30 minutes ahead, keep at least 16 GB of host RAM free (stop other VMs).
