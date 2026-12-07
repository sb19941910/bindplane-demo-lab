"""Scenario overlay manufacturing (real bdlpipe insert-point API; see configurations/pipelines/overlays/example.py).
Plant/line/zone tagging for industrial telemetry, OT alarm flag, per-plant Dynatrace security context, network telemetry to Dynatrace.
Insert points used: post-parse, pre-route, dest:dynatrace, route:bdl-src-*. No customer names: the customer attribute is added by the base enrich step from ${CUSTOMER}.
"""
def overlay(h):
    custom, p = h["custom"], h["p"]

    def drop(pid, name, cond):  # destination-side filter (same shape as the base reduction processors)
        return {"id": pid, "displayName": name, "type": "filter-by-condition",
                "parameters": p(telemetry_types=["Logs"], action="exclude", condition={"ottl": cond})}

    return {
        "post-parse": [custom("mfg-plant", "Manufacturing: plant, line, OT zone", "transform/mfg_plant", [
            'set(attributes["plant"], "plant-vienna")',
            'set(attributes["plant"], "plant-graz") where IsMatch(attributes["host.name"], "(03|04)$")',
            'set(attributes["plant"], "plant-linz") where IsMatch(attributes["host.name"], "(05|06)$")',
            'set(attributes["production.line"], "line-a") where IsMatch(attributes["host.name"], "(01|03|05)$")',
            'set(attributes["production.line"], "line-b") where IsMatch(attributes["host.name"], "(02|04|06)$")',
            'set(attributes["ot.zone"], "level-2-supervisory") where attributes["source.name"] == "network"',
            'set(attributes["ot.zone"], "it-ot-dmz") where attributes["source.name"] == "firewall" or attributes["source.name"] == "auth"',
            'set(attributes["ot.zone"], "level-3-site-ops") where attributes["ot.zone"] == nil',
            'set(attributes["ot.system"], "MES") where IsMatch(resource.attributes["service.name"], "^(checkout|cart|payment)$")',
            'set(attributes["ot.system"], "SCADA-gateway") where attributes["source.name"] == "network"',
        ])],
        "pre-route": [custom("mfg-alarm", "Manufacturing: OT alarm flag (WARN and above)", "transform/mfg_alarm", [
            'set(attributes["ot.alarm"], severity_number >= SEVERITY_NUMBER_WARN)',
            'set(attributes["asset.criticality"], "high") where attributes["ot.alarm"] == true and attributes["ot.zone"] == "level-2-supervisory"',
        ])],
        "dest:dynatrace": [custom("mfg-dt-context", "Dynatrace: security context = plant", "transform/mfg_dt_context", [
            'set(attributes["dt.security_context"], attributes["plant"])',
        ])],
        "route:bdl-src-http": ["dynatrace", "elasticsearch"],
        "route:bdl-src-syslog-tcp": ["dynatrace", "elasticsearch"],
        "route:bdl-src-syslog-udp": ["elasticsearch"],
    }
