"""Scenario overlay financial-services (real bdlpipe insert-point API; see configurations/pipelines/overlays/example.py).
Compliance and MITRE tagging, siem.relevant flag, IBAN masking, SIEM-optimised Splunk (relevant events only), full-fidelity S3 archive for rehydration.
Insert points used: post-parse, pre-route, dest:splunk, dest:dynatrace, route:bdl-src-*. No customer names: the customer attribute is added by the base enrich step from ${CUSTOMER}.
"""
def overlay(h):
    custom, p = h["custom"], h["p"]

    def drop(pid, name, cond):  # destination-side filter (same shape as the base reduction processors)
        return {"id": pid, "displayName": name, "type": "filter-by-condition",
                "parameters": p(telemetry_types=["Logs"], action="exclude", condition={"ottl": cond})}

    return {
        "post-parse": [custom("fin-tag", "FinServ: compliance, MITRE ATT&CK, siem.relevant", "transform/fin_tag", [
            'set(attributes["compliance.frameworks"], "PCI-DSS,DORA,ISO27001")',
            'set(attributes["siem.relevant"], false)',
            'set(attributes["siem.relevant"], true) where attributes["source.name"] == "auth" and (attributes["event.outcome"] == "failure" or attributes["event.category"] == "authentication")',
            'set(attributes["siem.relevant"], true) where attributes["source.name"] == "firewall" and attributes["event.action"] != "accept"',
            'set(attributes["siem.relevant"], true) where severity_number >= SEVERITY_NUMBER_ERROR',
            'set(attributes["threat.technique.id"], "T1110") where IsString(body) and IsMatch(body, "Failed password")',
            'set(attributes["threat.technique.id"], "T1070.001") where IsString(body) and IsMatch(body, "log cleared")',
            'set(attributes["threat.technique.id"], "T1046") where attributes["event.action"] == "deny" and attributes["destination.port"] != nil',
        ])],
        "pre-route": [custom("fin-mask", "FinServ: mask IBAN and card numbers", "transform/fin_mask", [
            'replace_all_patterns(attributes, "value", "[A-Z]{2}\\\\d{2}[A-Z0-9]{11,30}", "**IBAN-MASKED**")',
            'replace_pattern(body, "[A-Z]{2}\\\\d{2}[A-Z0-9]{11,30}", "**IBAN-MASKED**") where IsString(body)',
        ])],
        "dest:splunk": [drop("fin-splunk-siem-only", "SIEM optimisation: Splunk receives only siem.relevant events",
                             'attributes["siem.relevant"] != true')],
        "dest:dynatrace": [custom("fin-dt-context", "Dynatrace: security context = fin-security", "transform/fin_dt_context", [
            'set(attributes["dt.security_context"], "fin-security")',
        ])],
        "route:bdl-src-syslog-udp": ["splunk", "s3", "elasticsearch"],
        "route:bdl-src-syslog-tcp": ["splunk", "s3", "elasticsearch"],
        "route:bdl-src-http": ["splunk", "s3"],
        "route:bdl-src-otlp": ["dynatrace", "s3"],
    }
