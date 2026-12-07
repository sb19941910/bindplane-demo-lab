# Scenario example: one line that states the customer story

Status tags: TESTED = verified here (name the command), NOT-TESTED = needs live Bindplane or containers, UNSUPPORTED = not available in this lab.
All data is synthetic. The customer attribute comes from `${CUSTOMER}` in `scenario.env`.

## 1. Customer problem
Two or three sentences in the customer's words.

## 2. Demo objective
What the audience must believe after the demo, in one paragraph.

## 3. Architecture
```mermaid
flowchart LR
  G[generators] --> GW[gateway bdl-gateway + overlay]
  GW --> ES[(Elasticsearch)]
  GW --> S3[(S3 archive)]
```

## 4. Required components
Gateway, Elasticsearch, optional profiles (storage, splunk, fleet), destinations from `BDL_DESTINATIONS`.

## 5. Telemetry sources
| Source | Generator | Transport | Reading in the customer's world |
|---|---|---|---|
| application | gen-app | OTLP | example |

## 6. Collector fleet
Which groups, how many collectors, which labels (see fleet.overlay.yml). Needs OpAMP vars in `.env`.

## 7. Pipeline configuration
List every overlay processor with its insert point and purpose.

## 8. Destinations
Which `bdl-dest-*` and what each receives.

## 9. Startup commands
```bash
make scenario-use S=example
make scenario-check S=example
make scenario-pipeline-check
make scenario-pipeline-apply
make scenario-up
```

## 10. Demo walkthrough
Numbered steps with commands.

## 11. Expected results
Observable results with tags.

## 12. Cleanup commands
```bash
make scenario-down
make scenario-clean
```
