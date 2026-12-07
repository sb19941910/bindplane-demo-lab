# Demo script: CUSTOMER, MINUTES minutes, AUDIENCE

Scenario: scenarios/NAME. Language: LANGUAGE. Presenter: NAME. Date: DATE.
Architecture sentence (say it once, early): Bindplane Cloud manages configuration and collector status; telemetry flows directly from the collectors to your destinations and never passes through the Bindplane service.

## Pre-demo checklist
| Check | Command | Expected |
|---|---|---|
| Lab healthy | `make doctor` | no FAIL lines |
| Stack up | `make status` | bdl containers running |
| Collectors connected | `make fleet-status` | collectors Connected |
| Data flowing | `make gen-stats` | event counters rising |
| Browser tabs | Bindplane Collectors, Configurations, Kibana, Splunk or Dynatrace | logged in |

## Time plan
| Min | Step | Type |
|---|---|---|
| 0-1 | Opening and the customer's challenge in their words | Tell |
| ... | one row per step | Tell-Show-Tell |
| last 2 | Close, value summary, next step | Tell |

## Step N: TITLE (N minutes)
- Customer challenge: their words.
- Tell (what to explain, 2 or 3 sentences): ...
- Show (exact clicks): ...
- Commands: `make ...`
- Bindplane screens: Collectors, Configurations, Rollout, History, Destinations
- Expected observation: concrete number or state. Tag TESTED only if measured.
- Tell (what it means for the customer): value in their terms.
- Fallback if it fails: ...

## Limitations box (say if asked, do not hide)
List the capabilities that were not run end to end.

## Post-demo
`make gen-down`, `make fleet-down`, `make down`. Full reset only with prompt 10.
