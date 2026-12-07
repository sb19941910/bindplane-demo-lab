"""Scenario overlay enterprise-it (real bdlpipe insert-point API; see configurations/pipelines/overlays/example.py).
Environment (dev/test/prod), data owner, classification, retention class, cost center; per-destination governance rules.
Insert points used: post-parse, pre-route, dest:elasticsearch, dest:s3, dest:dynatrace, route:bdl-src-*. No customer names: the customer attribute is added by the base enrich step from ${CUSTOMER}.
"""
def overlay(h):
    custom, p = h["custom"], h["p"]

    def drop(pid, name, cond):  # destination-side filter (same shape as the base reduction processors)
        return {"id": pid, "displayName": name, "type": "filter-by-condition",
                "parameters": p(telemetry_types=["Logs"], action="exclude", condition={"ottl": cond})}

    return {
        "post-parse": [custom("eit-env", "Enterprise IT: environment, owner, classification", "transform/eit_env", [
            'set(attributes["environment"], "prod")',
            'set(attributes["environment"], "test") where IsMatch(attributes["host.name"], "05$")',
            'set(attributes["environment"], "dev") where IsMatch(attributes["host.name"], "06$")',
            'set(attributes["data.owner"], "team-platform")',
            'set(attributes["data.owner"], "team-secops") where attributes["source.name"] == "auth" or attributes["source.name"] == "firewall"',
            'set(attributes["data.owner"], "team-network") where attributes["source.name"] == "network"',
            'set(attributes["data.classification"], "internal")',
            'set(attributes["data.classification"], "confidential") where attributes["data.owner"] == "team-secops"',
            'set(attributes["cost.center"], "cc-1000") where attributes["data.owner"] == "team-platform"',
            'set(attributes["cost.center"], "cc-2000") where attributes["data.owner"] != "team-platform"',
        ])],
        "pre-route": [custom("eit-retention", "Enterprise IT: retention class", "transform/eit_retention", [
            'set(attributes["retention.class"], "30d")',
            'set(attributes["retention.class"], "365d") where attributes["data.classification"] == "confidential"',
            'set(attributes["retention.class"], "7d") where attributes["environment"] == "dev"',
        ])],
        "dest:elasticsearch": [drop("eit-es-drop-nonprod", "Governance: no INFO/DEBUG from dev and test in Elasticsearch",
                                    '(attributes["environment"] == "dev" or attributes["environment"] == "test") and severity_number < SEVERITY_NUMBER_WARN')],
        "dest:s3": [custom("eit-s3-tag", "Governance: archive tag (compliance)", "transform/eit_s3_tag", [
            'set(attributes["archive.reason"], "compliance-" + attributes["retention.class"])',
        ])],
        "dest:dynatrace": [custom("eit-dt-context", "Dynatrace: security context = data owner", "transform/eit_dt_context", [
            'set(attributes["dt.security_context"], attributes["data.owner"])',
        ])],
        "route:bdl-src-otlp": ["dynatrace", "s3", "elasticsearch"],
        "route:bdl-src-syslog-udp": ["splunk", "s3"],
        "route:bdl-src-syslog-tcp": ["splunk", "s3", "elasticsearch"],
        "route:bdl-src-http": ["elasticsearch", "s3"],
    }
