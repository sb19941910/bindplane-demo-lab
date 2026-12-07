- destination-engineer: `KIBANA_ENCRYPTION_KEY` (>=32 chars, required by elastic.yml; already present in .env); `SPLUNK_PLATFORM` explicit opt-in.

## pipeline-engineer (2026-12-07)
Add to `.env.example` (no secrets):
```
# generators (pipeline-engineer)
GEN_PROFILE=normal            # normal|high|app-failure|infra-incident|security-incident|high-volume
EPS_APP=10  EPS_INFRA=10  EPS_SECURITY=20  EPS_NETWORK=10
BDL_DESTINATIONS=elasticsearch   # destination types wired into bdl-gateway: elasticsearch,s3,splunk,dynatrace
```
`SEED`, `SCENARIO`, `CUSTOMER` already exist. `BINDPLANE_OPAMP_ENDPOINT` / `BINDPLANE_SECRET_KEY` are currently empty in `.env`; the gateway needs them.
`.gitignore` must keep `.build/`. Compose modules use paths relative to the project directory (repo root), as set by scripts/compose.sh.
- storage-rehydration-engineer: no new variables required. Collectors that must rehydrate need container env `AWS_ENDPOINT_URL_S3=http://s3:8333`, `AWS_REGION=${S3_REGION}`, `AWS_ACCESS_KEY_ID=${S3_ACCESS_KEY}`, `AWS_SECRET_ACCESS_KEY=${S3_SECRET_KEY}` (set in `rehydrator` service). Optional real-AWS fallback would need `AWS_S3_REAL_BUCKET`, `AWS_REAL_ACCESS_KEY_ID`, `AWS_REAL_SECRET_ACCESS_KEY`, `AWS_REAL_REGION` (not added; only if the local alias approach fails).
