"""Scenario overlay admiral-siem (real bdlpipe insert-point API; see configurations/pipelines/overlays/example.py).
Reference port of the ~/admiral-demo SIEM story (concepts only): siem.relevant flag, PII masks, SIEM reduction on Elasticsearch, full stream to Dynatrace.
Insert points used: post-parse, pre-route, dest:elasticsearch, dest:dynatrace. No customer names: the customer attribute is added by the base enrich step from ${CUSTOMER}.
"""
def overlay(h):
    custom, p = h["custom"], h["p"]

    def drop(pid, name, cond):  # destination-side filter (same shape as the base reduction processors)
        return {"id": pid, "displayName": name, "type": "filter-by-condition",
                "parameters": p(telemetry_types=["Logs"], action="exclude", condition={"ottl": cond})}

    return {
        "post-parse": [custom("adm-siem", "SIEM relevance (firewall non-accept, auth/sudo, link down, errors)", "transform/adm_siem", [
            'set(attributes["siem.relevant"], false)',
            'set(attributes["siem.relevant"], true) where attributes["source.name"] == "firewall" and attributes["event.action"] != "accept"',
            'set(attributes["siem.relevant"], true) where attributes["source.name"] == "auth" and (attributes["process.name"] == "sshd" or attributes["process.name"] == "sudo" or attributes["process.name"] == "auditd")',
            'set(attributes["siem.relevant"], true) where attributes["snmp.if_oper_status"] == "down"',
            'set(attributes["siem.relevant"], true) where severity_number >= SEVERITY_NUMBER_ERROR',
        ])],
        "pre-route": [custom("adm-mask", "Mask customer PII (IBAN AT, phone +43, player id PL-)", "transform/adm_mask", [
            'replace_all_patterns(attributes, "value", "AT\\\\d{18}", "AT**************")',
            'replace_all_patterns(attributes, "value", "\\\\+43 \\\\d{3} \\\\d{7}", "+43 *** *******")',
            'replace_all_patterns(attributes, "value", "PL-\\\\d{8}", "PL-********")',
            'replace_pattern(body, "AT\\\\d{18}", "AT**************") where IsString(body)',
            'replace_pattern(body, "\\\\+43 \\\\d{3} \\\\d{7}", "+43 *** *******") where IsString(body)',
            'replace_pattern(body, "PL-\\\\d{8}", "PL-********") where IsString(body)',
        ])],
        "dest:elasticsearch": [drop("adm-es-siem-only", "SIEM reduction: Elasticsearch receives only siem.relevant events",
                                    'attributes["siem.relevant"] != true')],
        "dest:dynatrace": [custom("adm-dt-tag", "Dynatrace: keep full stream, tag as operations copy", "transform/adm_dt_tag", [
            'set(attributes["bdl.audience"], "operations")',
        ])],
    }
